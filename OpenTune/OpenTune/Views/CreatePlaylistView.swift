import ImagePlayground
import OpenTuneCore
import PhotosUI
import SwiftUI

struct CreatePlaylistView: View {
    @EnvironmentObject private var library: Library
    @PlayerHandle private var player
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openRoute) private var openRoute
    @StateObject private var previews = PreviewCoordinator()

    let initialSongs: [Song]
    let onCreate: ((String) -> Void)?

    init(initialSongs: [Song] = [], onCreate: ((String) -> Void)? = nil) {
        self.initialSongs = initialSongs
        self.onCreate = onCreate
        _selected = State(initialValue: initialSongs)
    }

    @State private var name = ""
    @State private var descriptionText = ""
    @State private var selected: [Song] = []
    @State private var recommendations: [Song] = []
    @State private var suggestionsExpanded = false
    @State private var loadingRecommendations = false
    @State private var recommendationsLoaded = false
    @State private var searchQuery = ""
    @State private var searchResults: [Song] = []
    @State private var searching = false
    @State private var customArtworkData: Data?
    @State private var photoItem: PhotosPickerItem?
    @State private var showImagePlayground = false
    @State private var showCamera = false
    @State private var showArtworkCustomizer = false
    @State private var errorMessage: String?

    private var canCreate: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !selected.isEmpty
    }

    var body: some View {
        let selectedIds = Set(selected.map(\.videoId))
        return NavigationStack {
            List {
                detailsSection
                suggestionsSection(selectedIds)
                searchSection(selectedIds)
            }
            .listStyle(.insetGrouped)
            .scrollDismissesKeyboard(.interactively)
            .bottomScrollClearance()
            .navigationTitle("New Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") { create() }
                        .fontWeight(.semibold)
                        .disabled(!canCreate)
                }
            }
            .task {
                guard !recommendationsLoaded else { return }
                recommendationsLoaded = true
                await loadRecommendations()
            }
            .sheet(isPresented: $showCamera) {
                CameraImagePicker { image in
                    if let data = image.jpegData(compressionQuality: 0.9),
                       let normalized = normalizedCoverJPEG(data) {
                        customArtworkData = normalized
                    }
                }
                .ignoresSafeArea()
            }
            .sheet(isPresented: $showArtworkCustomizer) {
                ArtworkCustomizerView { image in
                    if let data = image.jpegData(compressionQuality: 0.9),
                       let normalized = normalizedCoverJPEG(data) {
                        customArtworkData = normalized
                    }
                }
            }
            .task(id: searchQuery) {
                let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !query.isEmpty else {
                    searchResults = []
                    return
                }
                try? await Task.sleep(nanoseconds: 350_000_000)
                guard !Task.isCancelled else { return }
                searching = true
                defer { searching = false }
                let found = await SearchKit.shared.songs(matching: query)
                guard !Task.isCancelled, searchQuery.trimmingCharacters(in: .whitespacesAndNewlines) == query else { return }
                searchResults = found
            }
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task {
                    do {
                        if let data = try await item.loadTransferable(type: Data.self),
                           let normalized = normalizedCoverJPEG(data) {
                            customArtworkData = normalized
                        }
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                    photoItem = nil
                }
            }
            .modifier(ImagePlaygroundSheetModifier(isPresented: $showImagePlayground) { url in
                if let data = try? Data(contentsOf: url), let normalized = normalizedCoverJPEG(data) {
                    customArtworkData = normalized
                }
            })
            .alert("Couldn't Create Playlist", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    @ViewBuilder
    private var detailsSection: some View {
        Section {
            coverPicker
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: AppSpacing.xs, leading: 0, bottom: AppSpacing.xs, trailing: 0))
                .listRowSeparator(.hidden)
        }

        Section {
            TextField("Playlist name", text: $name)
                .font(.headline)
            TextField("Description (optional)", text: $descriptionText, axis: .vertical)
                .lineLimit(1...3)
        }
    }

    private func suggestionsSection(_ selectedIds: Set<String>) -> some View {
        Section {
            DisclosureGroup(isExpanded: $suggestionsExpanded) {
                if recommendations.isEmpty {
                    Text(loadingRecommendations ? "Finding songs you might like…" : "No suggestions yet — search below to add songs.")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.subtle)
                } else {
                    ForEach(recommendations) { song in
                        recommendationRow(song, added: selectedIds.contains(song.videoId))
                    }
                    let remaining = recommendations.filter { !selectedIds.contains($0.videoId) }
                    if !remaining.isEmpty {
                        Button {
                            selected.append(contentsOf: remaining)
                            Haptics.notification(.success)
                        } label: {
                            Label("Add all \(remaining.count) songs", systemImage: "plus.circle")
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundStyle(AppTheme.textAccent)
                    }
                }
            } label: {
                HStack(spacing: AppSpacing.xs) {
                    Label("Suggested Songs", systemImage: "sparkles")
                        .foregroundStyle(AppTheme.primaryText)
                    Spacer(minLength: 0)
                    if loadingRecommendations {
                        ProgressView()
                            .controlSize(.small)
                    } else if !recommendations.isEmpty {
                        Text("\(recommendations.count)")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(AppTheme.subtle)
                    }
                }
            }
        } footer: {
            Text("Up to 25 songs picked from your listening history and the catalogue. Expand to add them.")
        }
    }

    private func searchSection(_ selectedIds: Set<String>) -> some View {
        Section {
            HStack(spacing: AppSpacing.xs) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(AppTheme.subtle)
                    .accessibilityHidden(true)
                TextField("Search songs", text: $searchQuery)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                if searching {
                    ProgressView()
                        .controlSize(.small)
                } else if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(AppTheme.subtle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            if !searchQuery.isEmpty && !searching && searchResults.isEmpty {
                Text("No songs found. Try a different title or artist.")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.subtle)
            }
            ForEach(searchResults) { song in
                recommendationRow(song, added: selectedIds.contains(song.videoId))
            }
        } header: {
            Text("Search")
        }
    }

    private var coverPicker: some View {
        VStack(spacing: AppSpacing.xs) {
            coverPreview
                .frame(width: 160, height: 160)
                .shadow(color: .black.opacity(0.2), radius: 14, y: 8)
                .overlay(alignment: .bottomTrailing) {
                    Menu {
                        PhotosPicker(selection: $photoItem, matching: .images) {
                            Label("Choose from Photos", systemImage: "photo.on.rectangle")
                        }
                        Button {
                            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                                showCamera = true
                            } else {
                                errorMessage = String(localized: "Camera is not available on this device.")
                            }
                        } label: {
                            Label("Take Photo", systemImage: "camera")
                        }
                        Button {
                            showArtworkCustomizer = true
                        } label: {
                            Label("Customize Artwork", systemImage: "paintbrush.pointed")
                        }
                        ImagePlaygroundSupport { supported in
                            if supported {
                                Button {
                                    showImagePlayground = true
                                } label: {
                                    Label {
                                        Text("Create with Image Playground")
                                    } icon: {
                                        IntelligenceSymbol(size: 16)
                                    }
                                }
                            }
                        }
                        if customArtworkData != nil {
                            Button(role: .destructive) {
                                customArtworkData = nil
                            } label: {
                                Label("Use Automatic Cover", systemImage: "square.grid.2x2")
                            }
                        }
                    } label: {
                        Image(systemName: "camera.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.primaryText)
                            .frame(width: 40, height: 40)
                            .liquidGlass(in: Circle(), interactive: true)
                    }
                    .offset(x: 10, y: 10)
                    .accessibilityLabel("Change cover")
                }

            Text(customArtworkData == nil ? "Automatic collage from the songs you add" : "Custom cover")
                .font(.caption)
                .foregroundStyle(AppTheme.subtle)
                .padding(.top, AppSpacing.xs)
        }
    }

    @ViewBuilder
    private var coverPreview: some View {
        if let customArtworkData, let image = UIImage(data: customArtworkData) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 160, height: 160)
                .clipShape(RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous))
        } else {
            PlaylistCover(
                playlist: LocalPlaylist(id: "create-preview", name: name, songs: selected, createdAt: Date()),
                corner: AppRadius.lg
            )
        }
    }

    private func songRow<Trailing: View>(_ song: Song, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: AppSpacing.sm) {
            Artwork(url: song.thumbnailUrl)
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(AppTheme.primaryText)
                    .lineLimit(1)
                SubtitleLine(text: song.artist, explicit: song.isExplicit == true)
            }
            Spacer(minLength: 0)
            PreviewButton(song: song, previews: previews)
            trailing()
        }
    }

    private func recommendationRow(_ song: Song, added: Bool) -> some View {
        songRow(song) {
            Button {
                if added {
                    selected.removeAll { $0.videoId == song.videoId }
                } else {
                    selected.append(song)
                    Haptics.selection()
                    Task {
                        await UserMusicRecommendationManager.shared.recordPreference(for: song, event: .addedToPlaylist)
                        await UserMusicRecommendationManager.shared.recordOutcome(for: song, outcome: .selected)
                    }
                }
            } label: {
                Image(systemName: added ? "checkmark.circle.fill" : "plus.circle.fill")
                    .font(.title2)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(added ? AppTheme.subtle : AppTheme.textAccent)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(added ? "Remove \(song.title)" : "Add \(song.title)")
        }
    }

    private func loadRecommendations() async {
        loadingRecommendations = true
        defer { loadingRecommendations = false }
        let selectedIds = Set(selected.map(\.videoId))
        let kitRecommendations = await UserMusicRecommendationManager.shared.playlistGenerationRecommendations(
            seed: selected.last,
            excluding: selectedIds,
            limit: 25
        )
        let mixes = await LibraryIntelligence.generateActivityPlaylists(for: library.intelligenceStore, limitPerPlaylist: 20)
        var seen = selectedIds
        let songs = (kitRecommendations.map(\.song) + mixes.flatMap(\.songs)).filter { song in
            seen.insert(song.videoId).inserted
        }
        recommendations = Array(songs.prefix(25))
    }

    private func create() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseName = trimmedName.isEmpty ? "New Playlist" : trimmedName
        var finalName = baseName
        var suffix = 2
        while library.playlists.contains(where: { $0.name == finalName }) {
            finalName = "\(baseName) (\(suffix))"
            suffix += 1
        }
        let trimmedDescription = descriptionText.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = library.createPlaylist(
            finalName,
            description: trimmedDescription.isEmpty ? nil : trimmedDescription,
            songs: selected
        )
        if let customArtworkData {
            do {
                try library.setPlaylistArtwork(id, imageData: customArtworkData)
            } catch {
                errorMessage = error.localizedDescription
                return
            }
        }
        Haptics.notification(.success)
        if let onCreate {
            onCreate(finalName)
        } else {
            openRoute?(.playlist(id: id))
        }
        dismiss()
    }
}

struct CameraImagePicker: UIViewControllerRepresentable {
    let onImage: @MainActor (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator {
        Coordinator(onImage: onImage, dismiss: dismiss)
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onImage: @MainActor (UIImage) -> Void
        let dismiss: DismissAction

        init(onImage: @escaping @MainActor (UIImage) -> Void, dismiss: DismissAction) {
            self.onImage = onImage
            self.dismiss = dismiss
        }

        nonisolated func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            let image = info[.originalImage] as? UIImage
            Task { @MainActor in
                if let image {
                    onImage(image)
                }
                dismiss()
            }
        }

        nonisolated func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            Task { @MainActor in
                dismiss()
            }
        }
    }
}
