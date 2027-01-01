import Combine
import SwiftUI

/// "Manage Watch": Apple Watch controls on the iPhone. Every row drives a
/// real Listenify setting in WSEEngineCoordinator.
struct LWManageSettingsView: View {
    let accountID: String?

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: Library
    @State private var engine = WSEEngineCoordinator.shared
    @State private var watchLibrary = WLRECoordinator.shared
    @State private var showPairing = false
    @State private var confirmUnpair = false
    @State private var confirmRemoveAudio = false
    private let downloadRefreshTimer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        List {
            if engine.isPaired {
                if downloadToWatchEnabled {
                    liveDownloadSection
                }
                deviceSection
                playbackAndStorageSection
                watchFacesSection
                syncSection
                unpairSection
            } else {
                Section {
                    ContentUnavailableView(
                        "No Apple Watch Set Up",
                        systemImage: "applewatch",
                        description: Text("Pair an Apple Watch from Devices to manage it here.")
                    )
                    Button("Pair Apple Watch") { showPairing = true }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .navigationTitle("Manage Watch")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
        .task {
            engine.setAccountID(accountID)
            engine.start(library: library)
            engine.refreshHealthReport()
            watchLibrary.start(library: library)
            watchLibrary.refreshProgress()
        }
        .onReceive(downloadRefreshTimer) { _ in
            guard downloadToWatchEnabled else { return }
            watchLibrary.refreshProgress()
        }
        .fullScreenCover(isPresented: $showPairing) {
            LCWPairingSetupView(accountID: accountID)
                .environmentObject(library)
        }
        .confirmationDialog("Clear Downloaded Music?", isPresented: $confirmRemoveAudio, titleVisibility: .visible) {
            Button("Clear Downloaded Music", role: .destructive) { engine.removeAllAudioFromWatch() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Listenify removes every downloaded song from the watch. Your library on this iPhone is not changed.")
        }
        .confirmationDialog("Unpair Apple Watch?", isPresented: $confirmUnpair, titleVisibility: .visible) {
            Button("Unpair Apple Watch", role: .destructive) {
                engine.unpair()
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This cuts the watch off and removes the music Listenify synced to it. To connect it again you must generate a new pairing code and type it on the watch. Apple's own watch pairing is not changed.")
        }
    }

    // MARK: - Sections

    private var deviceSection: some View {
        Section("Apple Watch") {
            HStack(alignment: .center, spacing: AppSpacing.sm) {
                LCWWatchDeviceImageView(
                    modelIdentifier: engine.pairedWatch?.modelIdentifier,
                    deviceName: engine.pairedWatch?.deviceName ?? "Apple Watch",
                    height: 72
                )
                VStack(alignment: .leading, spacing: 3) {
                    Text(engine.pairedWatch?.deviceName ?? "Apple Watch")
                        .font(.headline)
                    LCWStatusBadge(
                        text: engine.syncState.title,
                        isPositive: engine.syncState == .synchronized || engine.syncState == .paired
                    )
                }
                Spacer(minLength: 0)
            }
            LCWInfoRow(title: "Model", value: engine.pairedWatch?.modelIdentifier ?? "Unknown")
            LCWInfoRow(title: "watchOS version", value: engine.pairedWatch?.systemVersion ?? "—")
            LCWInfoRow(title: "Listenify version", value: (engine.pairedWatch?.appVersion ?? "").isEmpty ? "—" : engine.pairedWatch?.appVersion ?? "—")
            LCWInfoRow(title: "Library", value: "\(engine.importedSongCount) songs · \(engine.importedPlaylistCount) playlists")
            LCWInfoRow(title: "Connection", value: engine.session.connectionSummary)
            LCWInfoRow(title: "Last successful sync", value: LCWFormatters.relative(engine.lastSyncAt))
        }
    }

    private var playbackAndStorageSection: some View {
        Section {
            Toggle("Server Stream", isOn: Binding(
                get: { engine.state.preferences.automatic.serverStream ?? true },
                set: { enabled in
                    update { preferences in
                        preferences.automatic.serverStream = enabled
                    }
                }
            ))
            Toggle("Stream Music from iPhone", isOn: Binding(
                get: { !engine.state.preferences.automatic.downloadNewEligibleMusic },
                set: { stream in
                    update { preferences in
                        preferences.automatic.downloadNewEligibleMusic = !stream
                        preferences.playbackMode = stream ? .companion : .independent
                        if stream {
                            preferences.syncedTrackIDs = []
                        }
                    }
                    if stream {
                        // Keep Watch copies up to date so playback also works
                        // when the iPhone is asleep or out of range.
                        watchLibrary.start(library: library)
                        watchLibrary.setAutomaticDownloadEnabled(true)
                    }
                }
            ))
            Picker("Playback Mode", selection: Binding(
                get: { engine.state.preferences.playbackMode },
                set: { mode in update { $0.playbackMode = mode } }
            )) {
                ForEach(LCWPlaybackMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            if engine.state.preferences.playbackMode == .independent {
                Toggle("Download to Watch", isOn: Binding(
                    get: { engine.state.preferences.automatic.downloadFullLibrary ?? false },
                    set: { enabled in
                        update { preferences in
                            preferences.automatic.downloadFullLibrary = enabled
                            if enabled {
                                preferences.automatic.downloadNewEligibleMusic = true
                            }
                        }
                        // Drive the real watch library replication engine, not
                        // only the preference: enabling starts downloads now.
                        watchLibrary.start(library: library)
                        watchLibrary.setAutomaticDownloadEnabled(enabled)
                        if enabled {
                            watchLibrary.downloadNow()
                        }
                        NSLog("WSE_TESTKIT downloadToWatch=%d", enabled ? 1 : 0)
                    }
                ))
            }
            Toggle("Download Eligible Music", isOn: preferenceBinding(\.automatic.downloadNewEligibleMusic))
            Toggle("Prefer Wi-Fi", isOn: preferenceBinding(\.automatic.preferWiFi))
            Toggle("Prefer While Charging", isOn: preferenceBinding(\.automatic.preferCharging))
            Toggle("Allow Cellular Transfers", isOn: preferenceBinding(\.automatic.allowCellular))
            Toggle("Automatic Storage Eviction", isOn: preferenceBinding(\.storage.automaticEviction))
            Picker("Download Limit", selection: Binding(
                get: { engine.state.preferences.storage.audioLimitBytes },
                set: { value in update { $0.storage.audioLimitBytes = value } }
            )) {
                ForEach(audioLimitOptions, id: \.self) { bytes in
                    Text(LCWFormatters.bytes(bytes)).tag(bytes)
                }
            }
            Button(role: .destructive) {
                confirmRemoveAudio = true
            } label: {
                Label("Clear Downloaded Music", systemImage: "trash")
            }
            .disabled(engine.downloadedAudioTasks.filter { $0.state != .cancelled }.isEmpty && engine.state.preferences.syncedTrackIDs.isEmpty)
        } header: {
            Text("Playback & Storage")
        } footer: {
            Text("Server Stream lets the Apple Watch search and resolve music directly from the server, even without this iPhone. Stream Music from iPhone streams your library from this iPhone to this Watch over the local connection, without internet for songs downloaded on this iPhone. With Independent Playback, Download to Watch downloads your full library to the watch in the background, even while the watch sleeps.")
        }
    }

    private var downloadToWatchEnabled: Bool {
        engine.state.preferences.playbackMode == .independent
            && (engine.state.preferences.automatic.downloadFullLibrary ?? false)
    }

    private var liveDownloadSection: some View {
        Section {
            WLRELiveDownloadCard(status: watchLibrary.liveStatus)
                .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                .listRowBackground(Color.clear)
        }
    }

    // MARK: - Watch Faces

    private var selectedFaceLook: IOSWatchFaceLook {
        if let raw = engine.state.preferences.automatic.watchFaceLook,
           let look = IOSWatchFaceLook(rawValue: raw) {
            return look
        }
        if let preset = engine.state.preferences.automatic.watchFacePreset,
           let parsed = IOSWatchFaceOption.parse(preset) {
            return parsed.look
        }
        return .aurora
    }

    private var selectedFaceDisplay: IOSWatchFaceDisplay {
        if let preset = engine.state.preferences.automatic.watchFacePreset,
           let parsed = IOSWatchFaceOption.parse(preset) {
            return parsed.display
        }
        return .nowPlaying
    }

    private var watchFacesSection: some View {
        let selectedLook = selectedFaceLook
        let selectedDisplay = selectedFaceDisplay
        return Section {
            VStack(alignment: .leading, spacing: 12) {
                Text("Pick a color and a screen for your Listenify watch face complication.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(IOSWatchFaceLook.allCases) { look in
                            let selected = look == selectedLook
                            Button {
                                selectWatchFace(display: selectedDisplay, look: look)
                            } label: {
                                VStack(spacing: 5) {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(LinearGradient(colors: look.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                                        .frame(width: 62, height: 70)
                                        .overlay {
                                            Image(systemName: selectedDisplay.symbol)
                                                .font(.callout.weight(.semibold))
                                                .foregroundStyle(.white)
                                        }
                                        .overlay(alignment: .topTrailing) {
                                            if selected {
                                                Image(systemName: "checkmark.circle.fill")
                                                    .font(.caption)
                                                    .foregroundStyle(.white)
                                                    .padding(4)
                                            }
                                        }
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .stroke(AppTheme.accent, lineWidth: selected ? 2.5 : 0)
                                        )
                                    Text(look.title)
                                        .font(.caption2.weight(selected ? .semibold : .regular))
                                        .foregroundStyle(selected ? AppTheme.primaryText : AppTheme.subtle)
                                        .lineLimit(1)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(look.title) watch face")
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 2)
                }

                Picker("Complication", selection: Binding(
                    get: { selectedFaceDisplay },
                    set: { display in
                        selectWatchFace(display: display, look: selectedLook)
                    }
                )) {
                    ForEach(IOSWatchFaceDisplay.allCases) { display in
                        Label(display.title, systemImage: display.symbol).tag(display)
                    }
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text("How to set it up")
                        .font(.footnote.weight(.semibold))
                    Text("1. Pick a color and a screen above.\n2. On Apple Watch, touch and hold the watch face, then tap Edit.\n3. Tap Complications, then choose Listenify.\n4. Choose Follow Watch Face. It now uses this style and screen.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AppTheme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .padding(.vertical, 4)
        } header: {
            Text("Watch Faces")
        } footer: {
            Text("16 colors and 15 screens give 240 faces. The watch app has the same gallery in its menu, and the choice syncs between iPhone and Apple Watch.")
        }
    }

    private func selectWatchFace(display: IOSWatchFaceDisplay, look: IOSWatchFaceLook) {
        let presetID = "\(display.rawValue)-\(look.rawValue)"
        update { preferences in
            preferences.automatic.watchFacePreset = presetID
            preferences.automatic.watchFaceLook = look.rawValue
        }
    }

    private var syncSection: some View {
        Section("Sync & Schedule") {
            Button {
                engine.syncNow()
            } label: {
                Label("Sync Now", systemImage: "arrow.triangle.2.circlepath")
            }
            Toggle("Automatic Watch Sync", isOn: Binding(
                get: { engine.state.preferences.automatic.automaticEnabled },
                set: { enabled in
                    update { preferences in
                        preferences.automatic.automaticEnabled = enabled
                    }
                    if enabled {
                        engine.syncToAvailableWatches()
                    }
                }
            ))
        }
    }

    private var unpairSection: some View {
        Section("Watch Access") {
            Button("Unpair Apple Watch", role: .destructive) {
                confirmUnpair = true
            }
        }
    }

    // MARK: - Values and bindings

    private var audioLimitOptions: [Int64] {
        [1, 2, 4, 8, 16, 32].map { Int64($0) * 1_000_000_000 }
    }

    private func preferenceBinding(_ keyPath: WritableKeyPath<LCWSyncPreferences, Bool>) -> Binding<Bool> {
        Binding(
            get: { engine.state.preferences[keyPath: keyPath] },
            set: { newValue in
                update { $0[keyPath: keyPath] = newValue }
            }
        )
    }

    private func update(_ mutate: @escaping (inout LCWSyncPreferences) -> Void) {
        engine.updatePreferences(mutate)
        WSESyncScheduler.shared.scheduleNextIfNeeded()
    }
}

/// Watch face colors shown in Manage Watch. Raw values and colors match the
/// shared watch catalog so preset IDs are identical on both devices.
private enum IOSWatchFaceLook: String, CaseIterable, Identifiable {
    case aurora, midnight, sunset, rose, forest, ocean, gold, ice
    case lavender, ember, mint, cobalt, crimson, sand, mono, neon

    var id: String { rawValue }

    var title: String {
        switch self {
        case .aurora: return "Aurora"
        case .midnight: return "Midnight"
        case .sunset: return "Sunset"
        case .rose: return "Rose"
        case .forest: return "Forest"
        case .ocean: return "Ocean"
        case .gold: return "Gold"
        case .ice: return "Ice"
        case .lavender: return "Lavender"
        case .ember: return "Ember"
        case .mint: return "Mint"
        case .cobalt: return "Cobalt"
        case .crimson: return "Crimson"
        case .sand: return "Sand"
        case .mono: return "Mono"
        case .neon: return "Neon"
        }
    }

    var colors: [Color] {
        switch self {
        case .aurora: return [Color(red: 0.36, green: 0.25, blue: 0.82), Color(red: 0.14, green: 0.48, blue: 0.55), Color(red: 0.07, green: 0.06, blue: 0.14)]
        case .midnight: return [Color(red: 0.11, green: 0.16, blue: 0.42), Color(red: 0.06, green: 0.11, blue: 0.23), Color(red: 0.03, green: 0.04, blue: 0.08)]
        case .sunset: return [Color(red: 1.00, green: 0.48, blue: 0.27), Color(red: 0.70, green: 0.23, blue: 0.42), Color(red: 0.16, green: 0.07, blue: 0.19)]
        case .rose: return [Color(red: 0.96, green: 0.45, blue: 0.71), Color(red: 0.75, green: 0.23, blue: 0.48), Color(red: 0.16, green: 0.05, blue: 0.11)]
        case .forest: return [Color(red: 0.18, green: 0.55, blue: 0.34), Color(red: 0.08, green: 0.35, blue: 0.29), Color(red: 0.03, green: 0.09, blue: 0.06)]
        case .ocean: return [Color(red: 0.12, green: 0.56, blue: 1.00), Color(red: 0.04, green: 0.31, blue: 0.54), Color(red: 0.02, green: 0.08, blue: 0.15)]
        case .gold: return [Color(red: 0.96, green: 0.77, blue: 0.33), Color(red: 0.69, green: 0.48, blue: 0.12), Color(red: 0.14, green: 0.09, blue: 0.02)]
        case .ice: return [Color(red: 0.61, green: 0.84, blue: 1.00), Color(red: 0.29, green: 0.56, blue: 0.78), Color(red: 0.05, green: 0.11, blue: 0.18)]
        case .lavender: return [Color(red: 0.77, green: 0.65, blue: 1.00), Color(red: 0.48, green: 0.35, blue: 0.78), Color(red: 0.10, green: 0.07, blue: 0.19)]
        case .ember: return [Color(red: 1.00, green: 0.35, blue: 0.21), Color(red: 0.64, green: 0.13, blue: 0.09), Color(red: 0.12, green: 0.03, blue: 0.02)]
        case .mint: return [Color(red: 0.48, green: 0.95, blue: 0.75), Color(red: 0.18, green: 0.65, blue: 0.54), Color(red: 0.03, green: 0.13, blue: 0.10)]
        case .cobalt: return [Color(red: 0.23, green: 0.42, blue: 1.00), Color(red: 0.11, green: 0.18, blue: 0.66), Color(red: 0.03, green: 0.04, blue: 0.13)]
        case .crimson: return [Color(red: 0.90, green: 0.22, blue: 0.27), Color(red: 0.55, green: 0.07, blue: 0.13), Color(red: 0.13, green: 0.03, blue: 0.04)]
        case .sand: return [Color(red: 0.91, green: 0.79, blue: 0.61), Color(red: 0.66, green: 0.51, blue: 0.31), Color(red: 0.14, green: 0.10, blue: 0.05)]
        case .mono: return [Color(red: 0.83, green: 0.83, blue: 0.85), Color(red: 0.42, green: 0.42, blue: 0.46), Color(red: 0.07, green: 0.07, blue: 0.09)]
        case .neon: return [Color(red: 0.00, green: 0.90, blue: 1.00), Color(red: 1.00, green: 0.17, blue: 0.84), Color(red: 0.07, green: 0.00, blue: 0.09)]
        }
    }
}

private enum IOSWatchFaceDisplay: String, CaseIterable, Identifiable {
    case nowPlaying, playPause, shuffle, playLibrary, shuffleLibrary
    case library, favorites, recent, lyrics, radio, search
    case downloads, queue, dj, devices

    var id: String { rawValue }

    var title: String {
        switch self {
        case .nowPlaying: return "Now Playing"
        case .playPause: return "Play / Pause"
        case .shuffle: return "Shuffle"
        case .playLibrary: return "Play Library"
        case .shuffleLibrary: return "Shuffle Library"
        case .library: return "Library"
        case .favorites: return "Liked Songs"
        case .recent: return "Recently Played"
        case .lyrics: return "Lyrics"
        case .radio: return "Radio"
        case .search: return "Search"
        case .downloads: return "Downloads"
        case .queue: return "Queue"
        case .dj: return "DJ"
        case .devices: return "Devices"
        }
    }

    var symbol: String {
        switch self {
        case .nowPlaying: return "music.note"
        case .playPause: return "playpause.fill"
        case .shuffle: return "shuffle"
        case .playLibrary: return "play.circle.fill"
        case .shuffleLibrary: return "shuffle"
        case .library: return "music.note.list"
        case .favorites: return "heart.fill"
        case .recent: return "clock.arrow.circlepath"
        case .lyrics: return "quote.bubble"
        case .radio: return "dot.radiowaves.left.and.right"
        case .search: return "magnifyingglass"
        case .downloads: return "arrow.down.circle"
        case .queue: return "list.bullet"
        case .dj: return "waveform"
        case .devices: return "applewatch"
        }
    }
}

private enum IOSWatchFaceOption {
    static func parse(_ id: String) -> (display: IOSWatchFaceDisplay, look: IOSWatchFaceLook)? {
        guard let separator = id.lastIndex(of: "-") else { return nil }
        let displayRaw = String(id[..<separator])
        let lookRaw = String(id[id.index(after: separator)...])
        guard let display = IOSWatchFaceDisplay(rawValue: displayRaw),
              let look = IOSWatchFaceLook(rawValue: lookRaw) else { return nil }
        return (display, look)
    }
}

/// Liquid Glass live status shown while Download to Watch is on. Every value
/// comes from the persisted replication ledger, so it reflects real progress
/// into the Apple Watch: current song, next song and overall progress.
struct WLRELiveDownloadCard: View {
    let status: WLRELiveDownloadStatus

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "applewatch.radiowaves.left.and.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.accent)
                Text("Downloading to Apple Watch")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.primaryText)
                Spacer(minLength: 0)
                if status.isActive {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(AppTheme.accent)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Current song")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(AppTheme.subtle)
                    .textCase(.uppercase)
                Text(status.currentTitle ?? status.phase)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(AppTheme.primaryText)
                    .lineLimit(1)
                if let artist = status.currentArtist, !artist.isEmpty {
                    Text(artist)
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                        .lineLimit(1)
                }
            }

            if let next = status.nextTitle, !next.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.right.circle")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textAccent)
                    Text("Next: \(next)")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                        .lineLimit(1)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: min(1, max(0, status.fraction)))
                    .tint(AppTheme.accent)
                HStack {
                    Text(status.total > 0 ? "\(status.completed) of \(status.total) songs" : status.phase)
                    Spacer(minLength: 0)
                    Text("\(Int((status.fraction * 100).rounded()))%")
                        .monospacedDigit()
                }
                .font(.caption2)
                .foregroundStyle(AppTheme.subtle)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlass(
            in: RoundedRectangle(cornerRadius: 24, style: .continuous),
            tint: AppTheme.accent.opacity(0.12)
        )
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("download-to-watch-live-card")
    }
}
