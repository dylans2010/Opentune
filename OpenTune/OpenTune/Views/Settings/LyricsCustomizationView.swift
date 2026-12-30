import OpenTuneCore
import SwiftUI
import UniformTypeIdentifiers

/// Lyrics → Customization — the hub for the lightweight lyrics style system.
/// Progressive disclosure: the style gallery works alone; every section
/// editor drills into individual properties.
struct LyricsCustomizationView: View {
    @ObservedObject private var store = LyricCustomizationStore.shared
    @EnvironmentObject private var player: Player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var showFullPreview = false
    @State private var comparing = false
    @State private var isImporting = false
    @State private var importErrorMessage: String?
    @State private var showCreateStyle = false
    @State private var searchText = ""

    private var previewLines: [LyricLine]? {
        guard let lyrics = player.lyrics, lyrics.lineTexts.isEmpty == false else { return nil }
        if case let .synced(lines, _) = lyrics { return Array(lines.prefix(8)) }
        return nil
    }

    var body: some View {
        Form {
            if searchText.isEmpty {
                previewSection
                stylesSection
                myStylesSection
                customizeSection
                adaptiveSection
                advancedSection
            } else {
                searchResultsSection
            }
        }
        .navigationTitle("Customization")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search settings")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    store.undo()
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                }
                .disabled(!store.canUndo)
                .accessibilityLabel("Undo")

                Button {
                    store.redo()
                } label: {
                    Image(systemName: "arrow.uturn.forward")
                }
                .disabled(!store.canRedo)
                .accessibilityLabel("Redo")
            }
        }
        .fullScreenCover(isPresented: $showFullPreview) {
            LyricsFullPreview(lines: previewLines)
        }
        .sheet(isPresented: $showCreateStyle) {
            LyricCustomStyleEditor(style: nil)
        }
        .fileImporter(
            isPresented: $isImporting,
            allowedContentTypes: [.json, .plainText],
            allowsMultipleSelection: false
        ) { result in
            handleImport(result)
        }
        .alert("Couldn't Import Style", isPresented: Binding(
            get: { importErrorMessage != nil },
            set: { if !$0 { importErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { importErrorMessage = nil }
        } message: {
            Text(importErrorMessage ?? "The file couldn't be read.")
        }
    }

    // MARK: Preview

    private var previewSection: some View {
        Section {
            Button {
                Haptics.selection()
                showFullPreview = true
            } label: {
                previewCard(style: nil)
            }
            .buttonStyle(.plain)
            .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
            .accessibilityHint("Opens full-screen preview")

            if comparing {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Default")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.subtle)
                    previewCard(style: LyricStyleDocument.factoryCustomization)
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
            }

            HStack(spacing: AppSpacing.sm) {
                Image(systemName: "music.note.list")
                    .foregroundStyle(AppTheme.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text(store.activeStyleName)
                        .font(.subheadline.weight(.semibold))
                    if let label = store.adaptiveSourceLabel {
                        Text("Adaptive — \(label)")
                            .font(.caption)
                            .foregroundStyle(AppTheme.subtle)
                    } else {
                        Text("Current style")
                            .font(.caption)
                            .foregroundStyle(AppTheme.subtle)
                    }
                }
                Spacer()
                Toggle("Compare", isOn: $comparing.animation(reduceMotion ? nil : .easeOut(duration: 0.2)))
                    .labelsHidden()
                    .accessibilityLabel("Compare with default style")
            }
            if previewLines == nil {
                Label("Play a song to preview its real lyrics.", systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
            }
        } header: {
            Text("Live Preview")
        } footer: {
            Text("The preview uses the same renderer as the lyrics view.")
        }
    }

    private func previewCard(style: LyricCustomization?) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.black.opacity(0.85))
            LyricsCustomizationPreview(style: style, lines: previewLines, pointSize: 22)
                .padding(.horizontal, 12)
                .padding(.vertical, 18)
        }
    }

    // MARK: Built-in styles

    private var stylesSection: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(LyricStyleLibrary.builtIns) { definition in
                        LyricStyleCard(
                            styleId: definition.id,
                            name: definition.name,
                            subtitle: definition.subtitle,
                            style: definition.style,
                            selected: store.base.activeStyleId == definition.id,
                            favorite: store.isFavorite(definition.id),
                            previewLines: previewLines
                        ) {
                            Haptics.selection()
                            store.applyStyle(id: definition.id)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))

            if !store.recents.isEmpty {
                LyricStyleRail(
                    title: "Recently Used",
                    ids: store.recents,
                    previewLines: previewLines
                )
            }
            if !store.favorites.isEmpty {
                LyricStyleRail(
                    title: "Favorites",
                    ids: store.favorites,
                    previewLines: previewLines
                )
            }
        } header: {
            Text("Styles")
        }
    }

    // MARK: My Styles

    private var myStylesSection: some View {
        Section {
            ForEach(store.customStyles) { style in
                NavigationLink(value: SettingsDestination.lyricsEditor("custom-\(style.id)")) {
                    HStack(spacing: AppSpacing.sm) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(style.name)
                                .font(.body.weight(.medium))
                            if !style.detail.isEmpty {
                                Text(style.detail)
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.subtle)
                                    .lineLimit(1)
                            }
                        }
                        Spacer()
                        if store.base.activeStyleId == "custom-\(style.id)" {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(AppTheme.accent)
                        }
                        if store.isFavorite("custom-\(style.id)") {
                            Image(systemName: "star.fill")
                                .font(.caption)
                                .foregroundStyle(.yellow)
                        }
                    }
                }
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) {
                        store.deleteCustomStyle(id: style.id)
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    Button {
                        _ = store.duplicateStyle(id: "custom-\(style.id)")
                    } label: {
                        Label("Duplicate", systemImage: "doc.on.doc")
                    }
                    .tint(.gray)
                }
            }
            .onDelete { offsets in
                for index in offsets {
                    store.deleteCustomStyle(id: store.customStyles[index].id)
                }
            }

            Button {
                showCreateStyle = true
            } label: {
                Label("Create Style", systemImage: "plus.circle")
            }

            Button {
                isImporting = true
            } label: {
                Label("Import Style", systemImage: "square.and.arrow.down")
            }
        } header: {
            Text("My Styles")
        } footer: {
            Text("Custom styles are saved on this device and can be exported as .listenifylyric files.")
        }
    }

    // MARK: Customize

    private var customizeSection: some View {
        Section("Customize") {
            ForEach(LyricEditorSection.all) { section in
                NavigationLink(value: SettingsDestination.lyricsEditor(section.rawValue)) {
                    Label(section.title, systemImage: section.icon)
                }
            }
        }
    }

    // MARK: Adaptive

    private var adaptiveSection: some View {
        Section {
            NavigationLink(value: SettingsDestination.lyricsEditor("adaptive")) {
                Label("Adaptive Styles", systemImage: "sparkles.rectangle.stack")
            }
        } footer: {
            Text("Automatically switch styles per song, artist, album, playlist, genre, appearance or time of day.")
        }
    }

    // MARK: Advanced

    private var advancedSection: some View {
        Section {
            NavigationLink(value: SettingsDestination.lyricsEditor("wordEffects")) {
                Label("Word Effects", systemImage: "slider.horizontal.3")
            }
            Button(role: .destructive) {
                store.reset()
            } label: {
                Label("Restore Default Lyrics", systemImage: "arrow.counterclockwise")
            }
            .accessibilityIdentifier("lyrics-reset")
        } header: {
            Text("Advanced")
        } footer: {
            Text("Restore Default resets the active style — your custom styles and favorites are kept.")
        }
    }

    // MARK: Search

    private var searchResultsSection: some View {
        Section {
            ForEach(LyricEditorSection.matching(searchText)) { section in
                NavigationLink(value: SettingsDestination.lyricsEditor(section.rawValue)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Label(section.title, systemImage: section.icon)
                        Text(section.keywords.prefix(4).joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(AppTheme.subtle)
                    }
                }
            }
            if LyricEditorSection.matching(searchText).isEmpty {
                Text("No settings match “\(searchText)”.")
                    .foregroundStyle(AppTheme.subtle)
            }
        }
    }

    // MARK: Import

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case let .success(urls):
            guard let url = urls.first else { return }
            do {
                let style = try store.importStyle(from: url)
                Haptics.notification(.success)
                store.applyCustomStyle(style)
            } catch {
                importErrorMessage = "That file isn't a valid lyric style."
                Haptics.notification(.error)
            }
        case let .failure(error):
            importErrorMessage = error.localizedDescription
            Haptics.notification(.error)
        }
    }
}

// MARK: - Style card

private struct LyricStyleCard: View {
    let styleId: String
    let name: String
    let subtitle: String
    let style: LyricCustomization
    let selected: Bool
    let favorite: Bool
    let previewLines: [LyricLine]?
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.black.opacity(0.8))
                        .overlay {
                            LyricsCustomizationPreview(
                                style: style,
                                lines: previewLines,
                                animated: false,
                                pointSize: 17,
                                lineWindow: 3
                            )
                            .padding(8)
                        }
                    if favorite {
                        Image(systemName: "star.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(.yellow)
                            .padding(6)
                    }
                }
                .frame(width: 148, height: 104)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(selected ? AppTheme.accent : Color.white.opacity(0.12), lineWidth: selected ? 2 : 1)
                )

                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 4) {
                        Text(name)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.primaryText)
                        if selected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(AppTheme.accent)
                        }
                    }
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(AppTheme.subtle)
                        .lineLimit(1)
                }
            }
            .frame(width: 148)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(name) style")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu {
            Button {
                LyricCustomizationStore.shared.toggleFavorite(styleId)
            } label: {
                Label(favorite ? "Unfavorite" : "Favorite", systemImage: favorite ? "star.slash" : "star")
            }
            Button {
                _ = LyricCustomizationStore.shared.duplicateStyle(id: styleId)
            } label: {
                Label("Duplicate as Custom Style", systemImage: "doc.on.doc")
            }
            ShareLink(item: styleShareData(), preview: SharePreview(name)) {
                Label("Export Style", systemImage: "square.and.arrow.up")
            }
        }
    }

    private func styleShareData() -> Data {
        LyricCustomizationStore.shared.exportStyle(id: styleId) ?? Data()
    }
}

// MARK: - Horizontal style rail (recents / favorites)

private struct LyricStyleRail: View {
    let title: String
    let ids: [String]
    let previewLines: [LyricLine]?

    @ObservedObject private var store = LyricCustomizationStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.subtle)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(ids, id: \.self) { id in
                        if store.customization(for: id) != nil {
                            Button {
                                Haptics.selection()
                                if id.hasPrefix("custom-") {
                                    let raw = String(id.dropFirst("custom-".count))
                                    if let custom = store.customStyles.first(where: { $0.id == raw }) {
                                        store.applyCustomStyle(custom)
                                    }
                                } else {
                                    store.applyStyle(id: id)
                                }
                            } label: {
                                Text(store.styleName(for: id))
                                    .font(.caption.weight(.medium))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(
                                        store.base.activeStyleId == id ? AppTheme.accent.opacity(0.25) : Color.white.opacity(0.08),
                                        in: Capsule()
                                    )
                                    .foregroundStyle(AppTheme.primaryText)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .listRowInsets(EdgeInsets(top: 4, leading: 20, bottom: 4, trailing: 20))
    }
}

// MARK: - Full-screen preview

private struct LyricsFullPreview: View {
    let lines: [LyricLine]?
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = LyricCustomizationStore.shared

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            LyricsCustomizationPreview(lines: lines, pointSize: 30)
                .padding(24)
            VStack {
                HStack {
                    Spacer()
                    Text(store.activeStyleName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.6))
                        .padding(.top, 16)
                    Spacer()
                }
                Spacer()
            }
            VStack {
                HStack {
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(.white.opacity(0.7))
                            .padding(16)
                    }
                }
                Spacer()
            }
        }
    }
}
