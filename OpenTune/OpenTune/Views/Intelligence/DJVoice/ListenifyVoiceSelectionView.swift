import OpenTuneCore
import SwiftUI

struct ListenifyVoiceSelectionView: View {
    @ObservedObject private var profileManager = DJVoiceProfileManager.shared
    @ObservedObject private var coordinator = DJVoicePlaybackCoordinator.shared
    @ObservedObject private var service = ListenifyVoiceService.shared
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var languageFilter = ""
    @State private var favoritesOnly = false

    private var catalog: [ListenifyVoice] { service.catalog }

    private var languages: [String] {
        var seen = Set<String>()
        return catalog.flatMap { $0.languages.map(ListenifyVoiceCatalog.normalizedLanguageCode) }
            .filter { seen.insert($0).inserted }
            .sorted {
                ListenifyVoiceCatalog.languageDisplayName(for: $0)
                    .localizedCaseInsensitiveCompare(ListenifyVoiceCatalog.languageDisplayName(for: $1)) == .orderedAscending
            }
    }

    private var favorites: [ListenifyVoice] {
        catalog.filter { profileManager.favoriteVoiceIds.contains($0.id) }
    }

    private var recentlyUsed: [ListenifyVoice] {
        profileManager.recentlyUsedVoiceIds.compactMap { id in catalog.first { $0.id == id } }
    }

    private var filtered: [ListenifyVoice] {
        catalog.filter { voice in
            if favoritesOnly && !profileManager.favoriteVoiceIds.contains(voice.id) { return false }
            if !languageFilter.isEmpty
                && !voice.languages.map(ListenifyVoiceCatalog.normalizedLanguageCode).contains(languageFilter) { return false }
            if !query.isEmpty {
                let needle = query.lowercased()
                let haystack = ([voice.title] + voice.languages.map(ListenifyVoiceCatalog.languageDisplayName))
                    .joined(separator: " ").lowercased()
                if !haystack.contains(needle) { return false }
            }
            return true
        }
    }

    var body: some View {
        List {
            Section {
                Picker("Language", selection: $languageFilter) {
                    Text("All Languages").tag("")
                    ForEach(languages, id: \.self) { language in
                        Text(ListenifyVoiceCatalog.languageDisplayName(for: language)).tag(language)
                    }
                }
                .pickerStyle(.menu)
                .accessibilityLabel("Filter voices by language")
            }

            if !favorites.isEmpty && query.isEmpty && languageFilter.isEmpty {
                Section("Favorites") {
                    ForEach(favorites) { voice in voiceRow(voice) }
                }
            }

            if !recentlyUsed.isEmpty && query.isEmpty && languageFilter.isEmpty {
                Section("Recently Used") {
                    ForEach(recentlyUsed) { voice in voiceRow(voice) }
                }
            }

            Section {
                ForEach(filtered) { voice in voiceRow(voice) }
            } header: {
                Text(languageFilter.isEmpty ? "All Voices (\(filtered.count))" : "\(ListenifyVoiceCatalog.languageDisplayName(for: languageFilter)) Voices (\(filtered.count))")
            } footer: {
                if filtered.isEmpty {
                    Text(service.isLoading ? "Loading voices…" : "No voices match these filters.")
                } else {
                    Text("Listenify voices are generated online while the DJ speaks. If you're offline the DJ falls back to the system voice.")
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
                    Toggle("Favorites only", isOn: $favoritesOnly)
                } label: {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                }
                .accessibilityLabel("Filter voices")
            }
        }
        .task { service.refreshIfNeeded() }
    }

    private func voiceRow(_ voice: ListenifyVoice) -> some View {
        let isSelected = profileManager.activeProfile.voiceId == voice.id
        let isFavorite = profileManager.favoriteVoiceIds.contains(voice.id)
        let isPreviewing = coordinator.voiceState == .speaking && isSelected
        return HStack(spacing: AppSpacing.sm) {
            Button {
                select(voice)
            } label: {
                HStack(spacing: AppSpacing.sm) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name(of: voice))
                            .font(.body.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(AppTheme.primaryText)
                            .lineLimit(1)
                        Text(voiceDetail(voice))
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
            .accessibilityLabel(voiceAccessibilityLabel(voice, isSelected: isSelected))
            .accessibilityAddTraits(isSelected ? [.isSelected] : [])

            Button {
                profileManager.toggleFavoriteVoice(voice.id)
            } label: {
                Image(systemName: isFavorite ? "heart.fill" : "heart")
                    .foregroundStyle(isFavorite ? AppTheme.textAccent : AppTheme.subtle)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isFavorite ? "Remove \(name(of: voice)) from favorites" : "Add \(name(of: voice)) to favorites")

            Button {
                select(voice)
                Task { await coordinator.preview(text: DJVoiceScriptGenerator.defaultPreviewScript(language: profileManager.activeProfile.language)) }
            } label: {
                Image(systemName: isPreviewing ? "stop.fill" : "play.fill")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(coordinator.voiceState == .preparing || coordinator.voiceState == .generating)
            .accessibilityLabel(isPreviewing ? "Stop preview of \(name(of: voice))" : "Preview \(name(of: voice))")
        }
    }

    private func voiceDetail(_ voice: ListenifyVoice) -> String {
        if voice.isDefaultVoice { return "Default voice" }
        var seen = Set<String>()
        let names = voice.languages
            .map(ListenifyVoiceCatalog.normalizedLanguageCode)
            .filter { seen.insert($0).inserted }
            .prefix(3)
            .map(ListenifyVoiceCatalog.languageDisplayName)
        return names.joined(separator: " · ")
    }

    private func name(of voice: ListenifyVoice) -> String {
        voice.title
    }

    private func voiceAccessibilityLabel(_ voice: ListenifyVoice, isSelected: Bool) -> String {
        var parts = [name(of: voice)]
        if !voice.isDefaultVoice { parts.append(voiceDetail(voice)) }
        if isSelected { parts.append("Selected") }
        return parts.joined(separator: ", ")
    }

    private func select(_ voice: ListenifyVoice) {
        profileManager.updateActiveProfile { $0.voiceId = voice.id }
        profileManager.recordVoiceUse(voice.id)
        Haptics.selection()
    }
}
