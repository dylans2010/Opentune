import OpenTuneCore
import SwiftUI

struct SingView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SingContentView()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
    }
}

struct SingContentView: View {
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: Library
    @StateObject private var viewModel = SingViewModel()
    @AppStorage(SingPreparationCoordinator.autoPrepareKey) private var autoPrepare = true
    @AppStorage(SingPreparationCoordinator.prepareUpcomingKey) private var prepareUpcoming = true
    @AppStorage("sing.userEnabled") private var singEnabled = false
    @AppStorage("sing.useListenifyEngine") private var useListenifyEngine = true
    @State private var confirmDeleteStems = false
    @State private var modelPendingDeletion: SingModelDescriptor?
    @State private var showAdvanced = false

    private var availableModels: [SingModelDescriptor] { SingModelCatalog.all.filter(\.downloadable) }
    private var upcomingModels: [SingModelDescriptor] { SingModelCatalog.all.filter { !$0.downloadable } }

    var body: some View {
        Form {
            Section {
                Toggle("Sing", isOn: $singEnabled)
                    .accessibilityHint("Separates vocals on this device so you can sing along")
                if let song = player.current {
                    HStack(spacing: AppSpacing.sm) {
                        Artwork(url: song.thumbnailUrl)
                            .frame(width: 40, height: 40)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(song.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppTheme.primaryText)
                                .lineLimit(1)
                            Text(song.artist)
                                .font(.caption)
                                .foregroundStyle(AppTheme.subtle)
                                .lineLimit(1)
                        }
                    }
                } else {
                    Label("Play a song to sing along.", internalSymbol: .sing)
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.subtle)
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Vocals")
                        Spacer()
                        Text(vocalLevelText)
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(AppTheme.subtle)
                    }
                    Slider(value: Binding(
                        get: { player.singVocalLevel },
                        set: { player.setSingVocalLevel($0) }
                    ), in: 0...1)
                    .accessibilityLabel("Vocals")
                    .accessibilityValue(vocalLevelText)
                    HStack {
                        Text("Instrumental")
                        Spacer()
                        Text("Original")
                    }
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
                }
            } header: {
                Text("Sing")
            } footer: {
                Text("Sing plays the beat with the words you sing along to. Leave Vocals at Instrumental to remove them completely. Streaming songs use a temporary audio copy that never becomes a download, and separation runs on this device.")
            }

            Section {
                Toggle("Use Listenify Engine", isOn: $useListenifyEngine)
                    .accessibilityIdentifier("sing-use-listenify-engine")
                    .accessibilityHint("Uses real-time vocal separation during playback without storing processed songs")
            } header: {
                Text("Sing Engine")
            } footer: {
                Text("Use Listenify's real-time vocal separation engine for faster Sing activation without storing processed songs.")
            }

            if !useListenifyEngine {
                Section {
                    Toggle("Automatic Preparation", isOn: $autoPrepare)
                    Toggle("Prepare Upcoming Songs", isOn: $prepareUpcoming)
                        .disabled(!autoPrepare)
                } header: {
                    Text("Preparation")
                } footer: {
                    Text("With Automatic Preparation on, Listenify readies every song in your library in the background, starting with the song that is playing and the upcoming queue. Preparation is serial, runs only while the app is active, and yields to playback, Low Power Mode and thermal pressure. It never turns Sing on by itself.")
                }

                readySection

                Section {
                    ForEach(availableModels, id: \.id) { descriptor in
                        modelRow(descriptor)
                    }
                    if availableModels.isEmpty {
                        Text("No separation model is available yet.")
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.subtle)
                    }
                } header: {
                    Text("Separation Model")
                } footer: {
                    Text("The model is downloaded once and stays on this device until you delete it.")
                }

                Section {
                    if viewModel.isLoaded {
                        LabeledContent("Cache Storage", value: viewModel.stemsSizeText)
                        LabeledContent("Songs with separated vocals", value: "\(viewModel.stemsCount)")
                        LabeledContent("Downloaded models", value: viewModel.modelsSizeText)
                        if viewModel.stemsCount > 0 {
                            Button("Clear Sing Cache", role: .destructive) {
                                confirmDeleteStems = true
                            }
                        }
                    } else {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                    }
                } header: {
                    Text("Storage")
                } footer: {
                    Text("Separated audio is kept per song and survives relaunch, so a song only needs to be processed once.")
                }

                Section {
                    DisclosureGroup("Advanced", isExpanded: $showAdvanced) {
                        LabeledContent("Cached stems", value: "\(viewModel.stemsCount) songs")
                        LabeledContent("Stem cache", value: viewModel.stemsSizeText)
                        LabeledContent("Models", value: viewModel.modelsSizeText)
                        LabeledContent("Automatic preparation", value: autoPrepare ? "On" : "Off")
                        LabeledContent("Upcoming preparation", value: prepareUpcoming ? "On" : "Off")
                        LabeledContent("Ready songs", value: "\(readySongs.count)")
                        LabeledContent("Sing engine", value: player.singEngineDisplayName)
                        LabeledContent("Real-time diagnostics", value: player.singDiagnosticsSummary)
                        if let model = SingModelManager.shared.preferredReadyModel() {
                            LabeledContent("Separation model", value: model.displayName)
                        } else {
                            LabeledContent("Separation model", value: "Not installed")
                        }
                    }
                }

                if !upcomingModels.isEmpty {
                    Section("Not Available Yet") {
                        ForEach(upcomingModels, id: \.id) { descriptor in
                            LabeledContent(descriptor.displayName) {
                                Text("Coming later")
                                    .foregroundStyle(AppTheme.subtle)
                            }
                        }
                    }
                }

                Section("Credits") {
                    Text(SingModelCatalog.attributionText)
                        .font(.footnote)
                        .foregroundStyle(AppTheme.subtle)
                }
            }
        }
        .navigationTitle("Sing")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await viewModel.refresh()
            if singEnabled { player.refreshSingPreparation() }
        }
        .onChange(of: player.current?.videoId) {
            Task { await viewModel.refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .singStemsDidBecomeReady)) { _ in
            Task { await viewModel.refresh() }
        }
        .onChange(of: library.revision) { _, _ in
            Task { await viewModel.refresh() }
        }
        .onChange(of: singEnabled) { _, enabled in
            if enabled {
                player.activateSingStemsForCurrentSong()
                player.refreshSingPreparation()
            } else {
                player.disableSingForCurrentSong()
            }
        }
        .onChange(of: useListenifyEngine) { _, enabled in
            if enabled { viewModel.cancelAllDownloads() }
            player.setSingBackend(enabled ? .listenify : .legacy)
            Task {
                await viewModel.refresh()
            }
        }
        .onChange(of: autoPrepare) { player.refreshSingPreparation() }
        .onChange(of: prepareUpcoming) { player.refreshSingPreparation() }
        .alert(
            "Use the existing Sing engine?",
            isPresented: Binding(
                get: { player.singFallbackConfirmation != nil },
                set: { if !$0 { player.cancelSingLegacyFallback() } }
            )
        ) {
            Button("Use Existing Engine") { player.confirmSingLegacyFallback() }
            Button("Cancel", role: .cancel) { player.cancelSingLegacyFallback() }
        } message: {
            Text("Listenify Engine stopped: \(player.singFallbackConfirmation?.reason ?? "Processing could not continue"). The existing engine stores separated audio for this song on this device. Continue?")
        }
        .confirmationDialog("Delete all separated audio?", isPresented: $confirmDeleteStems, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { viewModel.deleteAllStems() }
        } message: {
            Text("Songs will need to be separated again before you can use Sing with them.")
        }
        .confirmationDialog(
            "Delete this model?",
            isPresented: Binding(get: { modelPendingDeletion != nil }, set: { if !$0 { modelPendingDeletion = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let descriptor = modelPendingDeletion { viewModel.deleteModel(descriptor) }
                modelPendingDeletion = nil
            }
        } message: {
            Text("You can download it again at any time.")
        }
    }

    private var readyEntries: [SingReadyEntry] {
        let preferred = SingModelManager.shared.preferredReadyModel()?.id
        return viewModel.readyEntries.filter { preferred == nil || $0.modelID == preferred }
    }

    private var readySongs: [Song] {
        var byId: [String: Song] = [:]
        for song in library.allLibrarySongs + library.liked + library.recent + library.downloads.map(\.song) {
            if byId[song.videoId] == nil { byId[song.videoId] = song }
        }
        if let current = player.current, byId[current.videoId] == nil {
            byId[current.videoId] = current
        }
        return readyEntries.compactMap { byId[$0.videoId] }
    }

    private var readySection: some View {
        Section {
            if readySongs.isEmpty {
                Text("No songs are ready yet. With Sing on and Automatic Preparation on, songs in your library become ready in the background.")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.subtle)
            } else {
                ForEach(Array(readySongs.enumerated()), id: \.element.videoId) { _, song in
                    Button {
                        Haptics.selection()
                        player.play([song], from: 0, source: .named("Ready", icon: "music.mic"))
                    } label: {
                        HStack(spacing: AppSpacing.sm) {
                            Artwork(url: song.thumbnailUrl)
                                .frame(width: 40, height: 40)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(song.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AppTheme.primaryText)
                                    .lineLimit(1)
                                Text(song.artistLine)
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.subtle)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "play.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppTheme.accent)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(song.title) by \(song.artistLine)")
                    .accessibilityHint("Plays this song with Sing")
                }
            }
        } header: {
            Text("Ready")
        } footer: {
            Text("These songs have separated vocals saved on this device, so Sing and Video Sing start instantly.")
        }
    }

    private var vocalLevelText: String {
        if player.singVocalLevel <= 0.01 { return "Instrumental" }
        if player.singVocalLevel >= 0.99 { return "Original" }
        return "\(Int((player.singVocalLevel * 100).rounded()))%"
    }

    private func modelRow(_ descriptor: SingModelDescriptor) -> some View {
        let state = viewModel.modelStates[descriptor.id] ?? .notDownloaded
        return VStack(alignment: .leading, spacing: AppSpacing.xs) {
            HStack(spacing: AppSpacing.sm) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(descriptor.displayName)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(AppTheme.primaryText)
                    Text(modelSubtitle(descriptor, state: state))
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }
                Spacer(minLength: 0)
                modelAction(descriptor, state: state)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            switch state {
            case .downloading(let progress):
                ProgressView(value: progress)
                    .accessibilityLabel("Downloading \(descriptor.displayName)")
                    .accessibilityValue("\(Int((progress * 100).rounded())) percent")
            case .failed(let error):
                Label(error.localizedDescription, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(AppTheme.destructive)
            case .ready, .notDownloaded:
                EmptyView()
            }
        }
        .padding(.vertical, 2)
    }

    private func modelSubtitle(_ descriptor: SingModelDescriptor, state: SingModelManager.ModelState) -> String {
        let size = descriptor.totalDownloadSizeBytes.map(viewModel.byteCount)
        switch state {
        case .ready:
            return [String(localized: "Downloaded"), size].compactMap { $0 }.joined(separator: " · ")
        case .downloading(let progress):
            return String(localized: "Downloading… \(Int((progress * 100).rounded()))%")
        case .failed:
            return String(localized: "Download failed")
        case .notDownloaded:
            return size ?? String(localized: "Not downloaded")
        }
    }

    @ViewBuilder
    private func modelAction(_ descriptor: SingModelDescriptor, state: SingModelManager.ModelState) -> some View {
        switch state {
        case .ready:
            Button(role: .destructive) {
                modelPendingDeletion = descriptor
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.bordered)
            .accessibilityLabel("Delete \(descriptor.displayName)")
            .accessibilityIdentifier("sing-delete-\(descriptor.id.rawValue)")
        case .downloading:
            Button("Cancel") {
                viewModel.cancelDownload(descriptor)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("sing-cancel-download-\(descriptor.id.rawValue)")
        case .failed:
            Button("Retry") {
                viewModel.download(descriptor)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("sing-retry-download-\(descriptor.id.rawValue)")
        case .notDownloaded:
            Button("Download") {
                viewModel.download(descriptor)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("sing-download-\(descriptor.id.rawValue)")
        }
    }
}

@MainActor
final class SingViewModel: ObservableObject {
    @Published private(set) var modelStates: [SingModelID: SingModelManager.ModelState] = [:]
    @Published private(set) var readyEntries: [SingReadyEntry] = []
    @Published private(set) var stemsSizeBytes: Int64 = 0
    @Published private(set) var stemsCount: Int = 0
    @Published private(set) var modelsSizeBytes: Int64 = 0
    @Published private(set) var isLoaded = false

    private let manager = SingModelManager.shared
    private let cache = SingStemCache.shared
    private var downloadTasks: [SingModelID: Task<Void, Never>] = [:]

    var stemsSizeText: String { byteCount(stemsSizeBytes) }
    var modelsSizeText: String { byteCount(modelsSizeBytes) }

    func byteCount(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    func refresh() async {
        for descriptor in SingModelCatalog.all {
            modelStates[descriptor.id] = manager.state(of: descriptor)
        }
        stemsSizeBytes = await cache.totalSizeBytes()
        stemsCount = await cache.entryCount()
        readyEntries = await cache.readyEntries()
        modelsSizeBytes = manager.totalSizeBytes()
        isLoaded = true
    }

    func download(_ descriptor: SingModelDescriptor) {
        guard downloadTasks[descriptor.id] == nil else { return }
        modelStates[descriptor.id] = .downloading(progress: 0)
        let box = WeakSingViewModelBox(self)
        let progress: @Sendable (Double) -> Void = { p in
            Task { @MainActor in box.viewModel?.setDownloadProgress(p, for: descriptor.id) }
        }
        downloadTasks[descriptor.id] = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.manager.download(descriptor, onProgress: progress)
            } catch let error as SingError {
                if error == .cancelled {
                    self.modelStates[descriptor.id] = self.manager.state(of: descriptor)
                } else {
                    self.modelStates[descriptor.id] = .failed(error)
                }
            } catch is CancellationError {
                self.modelStates[descriptor.id] = self.manager.state(of: descriptor)
            } catch {
                self.modelStates[descriptor.id] = .failed(.downloadFailed(error.localizedDescription))
            }
            self.downloadTasks[descriptor.id] = nil
            await self.refresh()
        }
    }

    func setDownloadProgress(_ progress: Double, for id: SingModelID) {
        modelStates[id] = .downloading(progress: progress)
    }

    func cancelDownload(_ descriptor: SingModelDescriptor) {
        downloadTasks[descriptor.id]?.cancel()
        downloadTasks[descriptor.id] = nil
        Task { await refresh() }
    }

    func cancelAllDownloads() {
        for task in downloadTasks.values { task.cancel() }
        downloadTasks.removeAll()
        SingModelManager.shared.cancelAllDownloads()
    }

    func deleteModel(_ descriptor: SingModelDescriptor) {
        downloadTasks[descriptor.id]?.cancel()
        downloadTasks[descriptor.id] = nil
        manager.delete(descriptor)
        Task { await refresh() }
    }

    func deleteAllStems() {
        Task {
            await cache.removeAll()
            await refresh()
        }
    }
}

private final class WeakSingViewModelBox: @unchecked Sendable {
    weak var viewModel: SingViewModel?
    init(_ viewModel: SingViewModel) { self.viewModel = viewModel }
}
