import OpenTuneCore
import SwiftUI

// MARK: - Account authorization

struct LCWAccountAuthorizationView: View {
    let accountID: String?
    let onCancel: () -> Void

    @State private var coordinator = LCWPairingCoordinator.shared

    private var isRegistering: Bool { coordinator.state == .registeringDevice }

    var body: some View {
        LCWSetupPage(
            stage: .confirm,
            title: isRegistering ? "Registering your watch" : "Connect your account",
            subtitle: isRegistering
                ? "Linking the watch to your Listenify devices."
                : "The watch uses the account you already have."
        ) {
            LCWGlowSymbol(symbol: "person.badge.key.fill", size: 76)

            VStack(alignment: .leading, spacing: AppSpacing.sm) {
                HStack(spacing: AppSpacing.sm) {
                    Image(systemName: accountID == nil ? "person.crop.circle.badge.exclamationmark" : "person.crop.circle.badge.checkmark")
                        .font(.system(size: 22))
                        .foregroundStyle(accountID == nil ? .orange : AppTheme.textAccent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(accountID == nil ? "Not signed in" : "Signed in to Listenify")
                            .font(.subheadline.weight(.semibold))
                        Text(accountID == nil ? "Sign in on this iPhone to continue." : "This account is shared with the watch.")
                            .font(.caption)
                            .foregroundStyle(AppTheme.subtle)
                    }
                    Spacer(minLength: 0)
                }

                Rectangle()
                    .fill(AppTheme.subtle.opacity(0.14))
                    .frame(height: 0.5)

                Text("Listenify sends a short-lived authorization to the watch. It holds a hashed account reference and watch scopes only — never your password, session cookie or a long-lived token.")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .lcwCard()

            if coordinator.state == .authorizingAccount {
                HStack(spacing: AppSpacing.xs) {
                    ProgressView()
                    Text("Authorizing…")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }
                .frame(maxWidth: .infinity)
            }

            if accountID == nil {
                Text("The watch cannot be registered without an account.")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .center)
            }

            if let message = coordinator.errorMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            }
        } footer: {
            Button {
                coordinator.authorizeAccount(accountID: accountID)
            } label: {
                Label("Authorize Apple Watch", systemImage: "lock.shield.fill")
            }
            .buttonStyle(LCWProminentButtonStyle())
            .disabled(accountID == nil)

            Button("Cancel", action: onCancel)
                .buttonStyle(LCWQuietButtonStyle())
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
        LCWSetupPage(
            stage: .personalize,
            title: "How do you want to listen?",
            subtitle: "Choose where the audio plays. You can change this later."
        ) {
            VStack(spacing: AppSpacing.xs) {
                ForEach(LCWPlaybackMode.allCases) { mode in
                    modeRow(mode)
                }
            }

            if !independentAvailable {
                Text("Independent playback is not available for your library right now. Provider songs may not be stored on the watch, so they play through your iPhone. Your own files can play on the watch.")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } footer: {
            Button {
                onChoose(selection)
            } label: {
                Text("Continue").frame(maxWidth: .infinity)
            }
            .buttonStyle(LCWProminentButtonStyle())
            .disabled(selection == .independent && !independentAvailable)
        }
        .task {
            capabilities = LCWPairingCoordinator.shared.watchCapabilities
        }
    }

    private func modeRow(_ mode: LCWPlaybackMode) -> some View {
        let disabled = mode == .independent && !independentAvailable
        let isSelected = selection == mode

        return Button {
            selection = mode
        } label: {
            HStack(alignment: .top, spacing: AppSpacing.sm) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20))
                    .foregroundStyle(isSelected ? AppTheme.accent : AppTheme.subtle.opacity(0.6))

                VStack(alignment: .leading, spacing: 3) {
                    Text(mode.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.primaryText)
                    Text(description(mode))
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                        .fixedSize(horizontal: false, vertical: true)
                    if disabled {
                        Text("Unavailable: no eligible audio for this watch")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.orange)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(AppSpacing.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isSelected ? AppTheme.accent.opacity(0.10) : AppTheme.card.opacity(0.85),
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(
                        isSelected ? AppTheme.accent.opacity(0.45) : AppTheme.primaryText.opacity(0.06),
                        lineWidth: isSelected ? 1.5 : 1
                    )
            }
            .opacity(disabled ? 0.55 : 1)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    private func description(_ mode: LCWPlaybackMode) -> String {
        switch mode {
        case .companion:
            return "Control music playing on your iPhone from your wrist."
        case .independent:
            return "Play directly on the watch when the content allows it."
        case .automatic:
            return "Listenify picks an available experience. It never changes the audio output without asking."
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
        LCWSetupPage(
            stage: .personalize,
            title: "Choose your music",
            subtitle: "Pick what you want available on your Apple Watch."
        ) {
            searchField

            if !library.playlists.isEmpty {
                VStack(alignment: .leading, spacing: AppSpacing.xs) {
                    sectionLabel("Playlists")
                    VStack(spacing: 0) {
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
                    .lcwCard(padding: 0)
                }
            }

            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                sectionLabel("Songs")
                VStack(spacing: 0) {
                    ForEach(filteredSongs.prefix(300)) { song in
                        selectionRow(
                            title: song.title,
                            detail: song.artist + eligibilitySuffix(song),
                            isOn: selectedTracks.contains(song.videoId)
                        ) {
                            toggle(song.videoId, in: &selectedTracks)
                        }
                    }
                }
                .lcwCard(padding: 0)

                if filteredSongs.count > 300 {
                    Text("Showing the first 300 matches. Search to narrow the list.")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.subtle)
                }
            }

            summary
        } footer: {
            Button {
                onCommit(selectedTracks, selectedPlaylists)
            } label: {
                Text("Continue").frame(maxWidth: .infinity)
            }
            .buttonStyle(LCWProminentButtonStyle())

            Button("Skip for Now", action: onSkip)
                .buttonStyle(LCWQuietButtonStyle())
        }
        .task {
            selectedTracks = coordinator.selectedTrackIDs
            selectedPlaylists = coordinator.selectedPlaylistIDs
        }
    }

    private var searchField: some View {
        HStack(spacing: AppSpacing.xs) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(AppTheme.subtle)
            TextField("Search your library", text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(AppTheme.subtle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .font(.subheadline)
        .padding(.horizontal, AppSpacing.sm)
        .frame(height: 44)
        .background(AppTheme.card.opacity(0.85), in: Capsule())
        .overlay { Capsule().strokeBorder(AppTheme.primaryText.opacity(0.06), lineWidth: 1) }
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .textCase(.uppercase)
            .foregroundStyle(AppTheme.subtle)
            .padding(.leading, AppSpacing.xxs)
    }

    private var filteredSongs: [Song] {
        let all = library.allLibrarySongs
        guard !query.isEmpty else { return all }
        return all.filter {
            $0.title.localizedCaseInsensitiveContains(query) || $0.artist.localizedCaseInsensitiveContains(query)
        }
    }

    private var summary: some View {
        HStack(spacing: AppSpacing.sm) {
            Button {
                selectedTracks.formUnion(library.likedIds)
            } label: {
                Label("Select Favorites", systemImage: "heart.fill")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(AppTheme.textAccent)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(AppTheme.accent.opacity(0.14), in: Capsule())

            Spacer(minLength: 0)

            Text("\(selectedTracks.count) songs · \(selectedPlaylists.count) playlists")
                .font(.caption)
                .foregroundStyle(AppTheme.subtle)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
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
                    .font(.system(size: 19))
                    .foregroundStyle(isOn ? AppTheme.accent : AppTheme.subtle.opacity(0.55))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.primaryText)
                        .lineLimit(1)
                    Text(detail)
                        .font(.caption2)
                        .foregroundStyle(AppTheme.subtle)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, AppSpacing.md)
            .padding(.vertical, 10)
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
        LCWSetupPage(
            stage: .personalize,
            title: "Keep music in sync",
            subtitle: "Choose what Listenify keeps up to date on the watch."
        ) {
            group("Content", symbol: "square.stack.3d.up.fill") {
                toggle("Favorite songs", $prefs.syncFavorites)
                toggle("Selected playlists", $prefs.syncSelectedPlaylists)
                toggle("Recently played", $prefs.syncRecentlyPlayed)
                toggle("Frequently played", $prefs.syncFrequentlyPlayed)
                toggle("New music in selected playlists", $prefs.syncNewMusicInPlaylists)
                toggle("Remove songs taken out of playlists", $prefs.removeDeletedFromPlaylists)
            }

            group("Details", symbol: "sparkles") {
                toggle("Artwork", $prefs.syncArtwork)
                toggle("Lyrics", $prefs.syncLyrics)
                toggle("Refresh library metadata", $prefs.refreshMetadata)
                toggle("Download new eligible music", $prefs.downloadNewEligibleMusic)
            }

            group("When to sync", symbol: "clock.arrow.circlepath") {
                toggle("Automatically sync when possible", $prefs.automaticEnabled)
                toggle("Prefer Wi-Fi", $prefs.preferWiFi)
                toggle("Prefer charging", $prefs.preferCharging)
                toggle("Allow cellular", $prefs.allowCellular)
            }

            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "info.circle")
                Text("watchOS decides when background work runs. Listenify asks for the best moment; it cannot promise an exact time.")
            }
            .font(.caption2)
            .foregroundStyle(AppTheme.subtle)
        } footer: {
            Button {
                onCommit(prefs)
            } label: {
                Text("Continue").frame(maxWidth: .infinity)
            }
            .buttonStyle(LCWProminentButtonStyle())
        }
        .task { prefs = LCWPairingCoordinator.shared.preferences.automatic }
    }

    private func group<Content: View>(
        _ title: String,
        symbol: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.caption.weight(.semibold))
                Text(title)
                    .font(.caption.weight(.semibold))
                    .textCase(.uppercase)
            }
            .foregroundStyle(AppTheme.subtle)
            .padding(.leading, AppSpacing.xxs)

            VStack(spacing: AppSpacing.xs) {
                content()
            }
            .lcwCard()
        }
    }

    private func toggle(_ title: String, _ binding: Binding<Bool>) -> some View {
        Toggle(title, isOn: binding)
            .font(.subheadline)
            .tint(AppTheme.accent)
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
        LCWSetupPage(
            stage: .personalize,
            title: "Watch storage",
            subtitle: "Keep room for watchOS and your other apps."
        ) {
            VStack(alignment: .leading, spacing: AppSpacing.sm) {
                HStack(spacing: AppSpacing.sm) {
                    LCWIconTile(symbol: "internaldrive.fill", size: 38)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(availableBytes > 0 ? LCWFormatters.bytes(availableBytes) : "Not reported yet")
                            .font(.headline)
                        Text("Available on watch")
                            .font(.caption)
                            .foregroundStyle(AppTheme.subtle)
                    }
                    Spacer(minLength: 0)
                }

                VStack(spacing: AppSpacing.xs) {
                    LCWInfoRow(title: "Usable for Listenify", value: usable > 0 ? LCWFormatters.bytes(usable) : "Not reported yet")
                    LCWInfoRow(title: "Music limit", value: LCWFormatters.bytes(prefs.audioLimitBytes))
                    LCWInfoRow(title: "Artwork cache limit", value: LCWFormatters.bytes(prefs.artworkLimitBytes))
                }
                .lcwInnerSurface()
            }
            .lcwCard()

            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                HStack {
                    Text("Offline music limit")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(LCWFormatters.bytes(prefs.audioLimitBytes))
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.textAccent)
                        .monospacedDigit()
                }

                Slider(
                    value: Binding(
                        get: { Double(prefs.audioLimitBytes) / 1_000_000_000 },
                        set: { prefs.audioLimitBytes = Int64($0 * 1_000_000_000) }
                    ),
                    in: 0.5...maxAudioGB,
                    step: 0.5
                )
                .tint(AppTheme.accent)

                Text("Listenify keeps a safety margin of \(LCWFormatters.bytes(LCWStorageMath.safetyMargin(forAvailableBytes: availableBytes))).")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.subtle)
            }
            .lcwCard()

            Toggle("Automatically remove the oldest downloads", isOn: $prefs.removeOldDownloads)
                .font(.subheadline)
                .tint(AppTheme.accent)
                .lcwCard()

            Text(availableBytes == 0
                 ? "The Apple Watch has not reported its storage yet. Listenify only shows what the watch measures — nothing is estimated here."
                 : "These limits are estimates until the watch reports the real sizes after its first sync.")
                .font(.caption2)
                .foregroundStyle(AppTheme.subtle)
                .fixedSize(horizontal: false, vertical: true)
        } footer: {
            Button {
                onCommit(prefs)
            } label: {
                Text("Continue").frame(maxWidth: .infinity)
            }
            .buttonStyle(LCWProminentButtonStyle())
        }
        .task { prefs = LCWPairingCoordinator.shared.preferences.storage }
    }
}
