import OpenTuneCore
import SwiftUI

// MARK: - Account authorization

struct LCWAccountAuthorizationView: View {
    let accountID: String?
    let onCancel: () -> Void

    @State private var coordinator = LCWPairingCoordinator.shared

    var body: some View {
        ScrollView {
            VStack(spacing: AppSpacing.lg) {
                LCWStepHeader(
                    step: coordinator.state == .registeringDevice ? 5 : 4,
                    total: 11,
                    title: coordinator.state == .registeringDevice ? "Registering Your Apple Watch" : "Connect Your Account",
                    subtitle: coordinator.state == .registeringDevice
                        ? "Linking this watch to your Listenify devices."
                        : "Your watch uses your existing Listenify account."
                )

                VStack(alignment: .leading, spacing: AppSpacing.sm) {
                    Label {
                        Text(accountID == nil ? "Not signed in" : "Signed in to Listenify")
                            .font(.subheadline.weight(.semibold))
                    } icon: {
                        Image(systemName: accountID == nil ? "person.crop.circle.badge.exclamationmark" : "person.crop.circle.badge.checkmark")
                            .foregroundStyle(accountID == nil ? .orange : AppTheme.textAccent)
                    }

                    Text("Listenify sends a short-lived authorization to the watch. It contains a hashed account reference and the watch scopes only — never your password, your session cookie or a long-lived token.")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(AppSpacing.sm)
                .background(AppTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                if coordinator.state == .authorizingAccount {
                    HStack(spacing: AppSpacing.xs) {
                        ProgressView()
                        Text("Authorizing…").font(.caption).foregroundStyle(AppTheme.subtle)
                    }
                }

                if accountID == nil {
                    Text("Sign in to Listenify on this iPhone, then return here. The watch cannot be registered without an account.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                }

                if let message = coordinator.errorMessage {
                    Text(message).font(.caption).foregroundStyle(.orange).multilineTextAlignment(.center)
                }

                VStack(spacing: AppSpacing.xs) {
                    Button {
                        coordinator.authorizeAccount(accountID: accountID)
                    } label: {
                        Text("Authorize Apple Watch").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(accountID == nil)
                    Button("Cancel", action: onCancel)
                        .buttonStyle(.plain)
                        .foregroundStyle(AppTheme.subtle)
                }
            }
            .padding(AppSpacing.md)
        }
    }
}

// MARK: - Playback mode

struct LCWPlaybackModeSelectionView: View {
    let onChoose: (LCWPlaybackMode) -> Void

    @State private var capabilities: LCWCapabilities?
    @State private var selection: LCWPlaybackMode = .companion

    private var independentAvailable: Bool {
        capabilities?.supportsIndependentPlayback ?? false
    }

    var body: some View {
        ScrollView {
            VStack(spacing: AppSpacing.md) {
                LCWStepHeader(step: 6, total: 11, title: "How Do You Want to Listen?", subtitle: "You can change this later.")

                ForEach(LCWPlaybackMode.allCases) { mode in
                    modeRow(mode)
                }

                if !independentAvailable {
                    Text("Independent playback is not available for your library right now. Audio from streaming providers may not be stored on the watch, so those songs play through your iPhone. Imported files and Listenify downloads of your own files can play on the watch.")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                Button {
                    onChoose(selection)
                } label: {
                    Text("Continue").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(selection == .independent && !independentAvailable)
            }
            .padding(AppSpacing.md)
        }
        .task {
            capabilities = LCWPairingCoordinator.shared.watchCapabilities
        }
    }

    private func modeRow(_ mode: LCWPlaybackMode) -> some View {
        let disabled = mode == .independent && !independentAvailable
        return Button {
            selection = mode
        } label: {
            HStack(alignment: .top, spacing: AppSpacing.sm) {
                Image(systemName: selection == mode ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(disabled ? AppTheme.subtle : AppTheme.textAccent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(mode.title).font(.subheadline.weight(.semibold))
                    Text(description(mode)).font(.caption).foregroundStyle(AppTheme.subtle)
                    if disabled {
                        Text("Unavailable: no eligible audio for this watch")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                }
                Spacer()
            }
            .padding(AppSpacing.sm)
            .background(AppTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .opacity(disabled ? 0.55 : 1)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    private func description(_ mode: LCWPlaybackMode) -> String {
        switch mode {
        case .companion:
            return "Control music playing on your iPhone directly from your Apple Watch."
        case .independent:
            return "Listen directly from your Apple Watch when the content allows it."
        case .automatic:
            return "Listenify chooses an available experience. It never switches audio output without asking."
        }
    }
}

// MARK: - Music selection

struct LCWMusicSelectionView: View {
    let onCommit: (Set<String>, Set<String>) -> Void
    let onSkip: () -> Void

    @EnvironmentObject private var library: Library
    @State private var coordinator = LCWPairingCoordinator.shared
    @State private var query = ""
    @State private var selectedTracks: Set<String> = []
    @State private var selectedPlaylists: Set<String> = []

    var body: some View {
        ScrollView {
            VStack(spacing: AppSpacing.md) {
                LCWStepHeader(step: 7, total: 11, title: "Choose Your Music", subtitle: "Select what you want available on your Apple Watch.")

                HStack {
                    TextField("Search your library", text: $query)
                        .textFieldStyle(.roundedBorder)
                    Button("Select Favorites") {
                        selectedTracks.formUnion(library.likedIds)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                if !library.playlists.isEmpty {
                    VStack(alignment: .leading, spacing: AppSpacing.xs) {
                        Text("Playlists").font(.caption.weight(.semibold)).foregroundStyle(AppTheme.subtle)
                        ForEach(library.playlists) { playlist in
                            selectionRow(
                                title: playlist.name,
                                detail: "\(playlist.songs.count) songs",
                                isOn: selectedPlaylists.contains(playlist.id)
                            ) {
                                toggle(playlist.id, in: &selectedPlaylists)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                VStack(alignment: .leading, spacing: AppSpacing.xs) {
                    Text("Songs").font(.caption.weight(.semibold)).foregroundStyle(AppTheme.subtle)
                    ForEach(filteredSongs.prefix(300)) { song in
                        selectionRow(
                            title: song.title,
                            detail: song.artist + eligibilitySuffix(song),
                            isOn: selectedTracks.contains(song.videoId)
                        ) {
                            toggle(song.videoId, in: &selectedTracks)
                        }
                    }
                    if filteredSongs.count > 300 {
                        Text("Showing the first 300 matches. Search to narrow the list.")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.subtle)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                summary

                VStack(spacing: AppSpacing.xs) {
                    Button {
                        onCommit(selectedTracks, selectedPlaylists)
                    } label: {
                        Text("Continue").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    Button("Skip for Now", action: onSkip)
                        .buttonStyle(.plain)
                        .foregroundStyle(AppTheme.subtle)
                }
            }
            .padding(AppSpacing.md)
        }
        .task {
            selectedTracks = coordinator.selectedTrackIDs
            selectedPlaylists = coordinator.selectedPlaylistIDs
        }
    }

    private var filteredSongs: [Song] {
        let all = library.allLibrarySongs
        guard !query.isEmpty else { return all }
        return all.filter {
            $0.title.localizedCaseInsensitiveContains(query) || $0.artist.localizedCaseInsensitiveContains(query)
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(selectedTracks.count) songs · \(selectedPlaylists.count) playlists")
                .font(.caption.weight(.semibold))
            Text("Metadata and artwork always fit easily. Only files you own locally can be stored on the watch; provider songs stay on this iPhone.")
                .font(.caption2)
                .foregroundStyle(AppTheme.subtle)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func eligibilitySuffix(_ song: Song) -> String {
        if song.isLocalTrack { return " · local file" }
        if library.downloads.contains(where: { $0.song.videoId == song.videoId }) { return " · downloaded" }
        return ""
    }

    private func selectionRow(title: String, detail: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: AppSpacing.sm) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isOn ? AppTheme.textAccent : AppTheme.subtle)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.subheadline).lineLimit(1)
                    Text(detail).font(.caption2).foregroundStyle(AppTheme.subtle).lineLimit(1)
                }
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func toggle(_ id: String, in set: inout Set<String>) {
        if set.contains(id) { set.remove(id) } else { set.insert(id) }
    }
}

// MARK: - Automatic sync

struct LCWAutomaticSyncView: View {
    let onCommit: (LCWAutoSyncPreferences) -> Void

    @State private var prefs = LCWAutoSyncPreferences()

    var body: some View {
        ScrollView {
            VStack(spacing: AppSpacing.md) {
                LCWStepHeader(step: 8, total: 11, title: "Keep Your Music in Sync", subtitle: "Choose what Listenify keeps up to date on the watch.")

                sectionContent("Content") {
                    toggle("Favorite songs", $prefs.syncFavorites)
                    toggle("Selected playlists", $prefs.syncSelectedPlaylists)
                    toggle("Recently played", $prefs.syncRecentlyPlayed)
                    toggle("Frequently played", $prefs.syncFrequentlyPlayed)
                    toggle("New music in selected playlists", $prefs.syncNewMusicInPlaylists)
                    toggle("Remove songs taken out of playlists", $prefs.removeDeletedFromPlaylists)
                }

                sectionContent("Details") {
                    toggle("Artwork", $prefs.syncArtwork)
                    toggle("Lyrics", $prefs.syncLyrics)
                    toggle("Refresh library metadata", $prefs.refreshMetadata)
                    toggle("Download new eligible music", $prefs.downloadNewEligibleMusic)
                }

                sectionContent("When to sync") {
                    toggle("Automatically sync when possible", $prefs.automaticEnabled)
                    toggle("Prefer Wi-Fi", $prefs.preferWiFi)
                    toggle("Prefer charging", $prefs.preferCharging)
                    toggle("Allow cellular", $prefs.allowCellular)
                }

                Text("watchOS decides when background work runs. Listenify asks for the best moment; it cannot promise an exact time.")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.subtle)

                Button {
                    onCommit(prefs)
                } label: {
                    Text("Continue").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(AppSpacing.md)
        }
        .task { prefs = LCWPairingCoordinator.shared.preferences.automatic }
    }

    private func sectionContent<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(AppTheme.subtle)
            VStack(spacing: AppSpacing.xs) { content() }
                .padding(AppSpacing.sm)
                .background(AppTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func toggle(_ title: String, _ binding: Binding<Bool>) -> some View {
        Toggle(title, isOn: binding)
            .font(.subheadline)
    }
}

// MARK: - Storage

struct LCWStorageConfigurationView: View {
    let availableBytes: Int64
    let onCommit: (LCWStoragePreferences) -> Void

    @State private var prefs = LCWStoragePreferences()

    private var usable: Int64 { LCWStorageMath.usableBytes(available: availableBytes) }
    private var maxAudioGB: Double { max(1, Double(availableBytes) / 1_000_000_000) }

    var body: some View {
        ScrollView {
            VStack(spacing: AppSpacing.md) {
                LCWStepHeader(step: 9, total: 11, title: "Manage Your Watch Storage", subtitle: "Keep room for watchOS and your other apps.")

                VStack(spacing: 4) {
                    LCWInfoRow(title: "Available on watch", value: availableBytes > 0 ? LCWFormatters.bytes(availableBytes) : "Not reported yet")
                    LCWInfoRow(title: "Usable for Listenify", value: usable > 0 ? LCWFormatters.bytes(usable) : "Not reported yet")
                    LCWInfoRow(title: "Music limit", value: LCWFormatters.bytes(prefs.audioLimitBytes))
                    LCWInfoRow(title: "Artwork cache limit", value: LCWFormatters.bytes(prefs.artworkLimitBytes))
                }
                .padding(AppSpacing.sm)
                .background(AppTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                VStack(alignment: .leading, spacing: AppSpacing.xs) {
                    Text("Offline music limit").font(.caption.weight(.semibold))
                    Slider(
                        value: Binding(
                            get: { Double(prefs.audioLimitBytes) / 1_000_000_000 },
                            set: { prefs.audioLimitBytes = Int64($0 * 1_000_000_000) }
                        ),
                        in: 0.5...maxAudioGB,
                        step: 0.5
                    )
                    Text("Listenify keeps a safety margin of \(LCWFormatters.bytes(LCWStorageMath.safetyMargin(forAvailableBytes: availableBytes))).")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.subtle)
                }
                .padding(AppSpacing.sm)
                .background(AppTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                Toggle("Automatically remove the oldest downloads", isOn: $prefs.removeOldDownloads)
                    .font(.subheadline)

                Text(availableBytes == 0
                     ? "The Apple Watch has not reported its storage yet. Listenify only shows what the watch measures — nothing is estimated here."
                     : "These limits are estimates until the watch reports the real sizes after its first sync.")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.subtle)

                Button {
                    onCommit(prefs)
                } label: {
                    Text("Continue").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(AppSpacing.md)
        }
        .task { prefs = LCWPairingCoordinator.shared.preferences.storage }
    }
}
