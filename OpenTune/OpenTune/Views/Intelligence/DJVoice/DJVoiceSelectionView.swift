import OpenTuneCore
import SwiftUI

/// Full voice catalog: every voice, every language, no English-only default.
/// Language and accent filters are derived from the catalog itself so the
/// list stays complete as voices are added. Selecting a voice records its use
/// and makes it the active profile's voice; the per-row preview plays the
/// default script in that voice, so previewing selects the voice first.
struct DJVoiceSelectionView: View {
    @ObservedObject private var profileManager = DJVoiceProfileManager.shared
    @ObservedObject private var coordinator = DJVoicePlaybackCoordinator.shared
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var languageFilter = ""
    @State private var accentFilter: DJVoiceAccent?
    @State private var favoritesOnly = false

    /// The full catalog as published by slice B. Every voice in every
    /// language is shown; nothing is filtered to English by default.
    private var catalog: [DJVoiceCatalogEntry] { DJVoiceCatalog.all }

    private var languages: [String] {
        DJVoiceCatalog.languages
    }

    private var accents: [DJVoiceAccent] {
        let values = catalog
            .filter { languageFilter.isEmpty || $0.language == languageFilter }
            .compactMap(\.accent)
        return Array(Set(values)).sorted { $0.title < $1.title }
    }

    private var favorites: [DJVoiceCatalogEntry] {
        catalog.filter { profileManager.favoriteVoiceIds.contains($0.id) }
    }

    private var recentlyUsed: [DJVoiceCatalogEntry] {
        profileManager.recentlyUsedVoiceIds.compactMap { id in catalog.first { $0.id == id } }
    }

    private var filtered: [DJVoiceCatalogEntry] {
        catalog.filter { entry in
            if favoritesOnly && !profileManager.favoriteVoiceIds.contains(entry.id) { return false }
            if !languageFilter.isEmpty && entry.language != languageFilter { return false }
            if let accentFilter, entry.accent != accentFilter { return false }
            if !query.isEmpty {
                let needle = query.lowercased()
                let haystack = [entry.displayName, DJVoiceCatalogEntry.languageDisplayName(for: entry.language), entry.accent?.title ?? "", entry.gender.title]
                    .joined(separator: " ").lowercased()
                if !haystack.contains(needle) { return false }
            }
            return true
        }
    }

    var body: some View {
        List {
            if !favorites.isEmpty && query.isEmpty && languageFilter.isEmpty && accentFilter == nil {
                Section("Favorites") {
                    ForEach(favorites) { entry in voiceRow(entry) }
                }
            }

            if !recentlyUsed.isEmpty && query.isEmpty && languageFilter.isEmpty && accentFilter == nil {
                Section("Recently Used") {
                    ForEach(recentlyUsed) { entry in voiceRow(entry) }
                }
            }

            Section {
                ForEach(filtered) { entry in voiceRow(entry) }
            } header: {
                Text("All Voices (\(filtered.count))")
            } footer: {
                if filtered.isEmpty {
                    Text("No voices match these filters.")
                } else {
                    Text("Voices speak once the voice model is downloaded. Until then the DJ uses the system voice — turn on “Use Voice Model for DJ” in Customize Voice to download it.")
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Choose a Voice")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Search voices")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Language", selection: $languageFilter) {
                        Text("All Languages").tag("")
                        ForEach(languages, id: \.self) { language in
                            Text(DJVoiceCatalogEntry.languageDisplayName(for: language)).tag(language)
                        }
                    }
                    Picker("Accent", selection: $accentFilter) {
                        Text("All Accents").tag(nil as DJVoiceAccent?)
                        ForEach(accents, id: \.self) { accent in
                            Text(accent.title).tag(Optional(accent))
                        }
                    }
                    Toggle("Favorites only", isOn: $favoritesOnly)
                } label: {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                }
                .accessibilityLabel("Filter voices")
            }
        }
        .onChange(of: languageFilter) { _, _ in accentFilter = nil }
    }

    private func voiceRow(_ entry: DJVoiceCatalogEntry) -> some View {
        let isSelected = profileManager.activeProfile.voiceId == entry.id
        let isFavorite = profileManager.favoriteVoiceIds.contains(entry.id)
        let isPreviewing = coordinator.voiceState == .speaking && isSelected
        return HStack(spacing: AppSpacing.sm) {
            Button {
                select(entry)
            } label: {
                HStack(spacing: AppSpacing.sm) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.displayName)
                            .font(.body.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(AppTheme.primaryText)
                            .lineLimit(1)
                        Text(voiceDetail(entry))
                            .font(.caption)
                            .foregroundStyle(AppTheme.subtle)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if isSelected {
                        Image(systemName: "checkmark")
                            .foregroundStyle(AppTheme.textAccent)
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(voiceAccessibilityLabel(entry, isSelected: isSelected))
            .accessibilityAddTraits(isSelected ? [.isSelected] : [])

            Button {
                profileManager.toggleFavoriteVoice(entry.id)
            } label: {
                Image(systemName: isFavorite ? "heart.fill" : "heart")
                    .foregroundStyle(isFavorite ? AppTheme.textAccent : AppTheme.subtle)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isFavorite ? "Remove \(entry.displayName) from favorites" : "Add \(entry.displayName) to favorites")

            Button {
                select(entry)
                Task { await coordinator.preview(text: DJVoiceScriptGenerator.defaultPreviewScript(language: entry.language)) }
            } label: {
                Image(systemName: isPreviewing ? "stop.fill" : "play.fill")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(coordinator.voiceState == .preparing || coordinator.voiceState == .generating)
            .accessibilityLabel(isPreviewing ? "Stop preview of \(entry.displayName)" : "Preview \(entry.displayName)")
        }
    }

    private func voiceDetail(_ entry: DJVoiceCatalogEntry) -> String {
        var parts = [DJVoiceCatalogEntry.languageDisplayName(for: entry.language)]
        if let accent = entry.accent { parts.append(accent.title) }
        parts.append(entry.gender.title)
        return parts.joined(separator: " · ")
    }

    private func voiceAccessibilityLabel(_ entry: DJVoiceCatalogEntry, isSelected: Bool) -> String {
        var parts = [entry.displayName, voiceDetail(entry)]
        if isSelected { parts.append("Selected") }
        return parts.joined(separator: ", ")
    }

    private func select(_ entry: DJVoiceCatalogEntry) {
        profileManager.updateActiveProfile { $0.voiceId = entry.id }
        profileManager.recordVoiceUse(entry.id)
        Haptics.selection()
    }
}
