import Foundation
import OpenTuneCore
import SwiftUI

struct UserRecommendationArtist: Codable, Hashable, Sendable {
    var browseId: String
    var name: String
    var subtitle: String
    var thumbnailUrl: String?

    var id: String { browseId }
}

struct UserRecommendationProfile: Codable, Hashable, Sendable {
    var schemaVersion: Int
    var genres: [String]
    var languages: [String]
    var artists: [UserRecommendationArtist]
    var moods: [String]
    var discoveryPreference: Double
    var allowExplicit: Bool
    var completedAt: Date

    init(
        genres: [String],
        languages: [String],
        artists: [UserRecommendationArtist],
        moods: [String],
        discoveryPreference: Double,
        allowExplicit: Bool,
        completedAt: Date = Date()
    ) {
        schemaVersion = 1
        self.genres = genres
        self.languages = languages
        self.artists = artists
        self.moods = moods
        self.discoveryPreference = discoveryPreference
        self.allowExplicit = allowExplicit
        self.completedAt = completedAt
    }
}

@MainActor
final class UserRecommendationProfileStore: ObservableObject {
    static let shared = UserRecommendationProfileStore()
    private static let storageKey = "recommendations.userRecommendationProfile.v1"

    @Published private(set) var profile: UserRecommendationProfile?

    var hasCompleted: Bool { profile != nil }

    private init() {
        guard let data = UserDefaults.standard.data(forKey: Self.storageKey),
              let stored = try? JSONDecoder().decode(UserRecommendationProfile.self, from: data) else { return }
        profile = stored
    }

    func complete(_ profile: UserRecommendationProfile) {
        self.profile = profile
        if let data = try? JSONEncoder().encode(profile) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
        UserDefaults.standard.set(profile.discoveryPreference, forKey: UserMusicRecommendationManager.discoveryTuningKey)
        UserDefaults.standard.set(profile.allowExplicit, forKey: UserMusicRecommendationManager.explicitTuningKey)
        UserDefaults.standard.set(profile.languages, forKey: "recommendations.preferredLanguages")
        UserDefaults.standard.set(profile.moods, forKey: "recommendations.preferredMoods")
    }
}

private struct UserRecommendationArtistSection: Identifiable, Sendable {
    var id: String
    var title: String
    var query: String
    var artists: [UserRecommendationArtist]
}

struct UserRecommendationPickerUI: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: Library

    @State private var step = 0
    @State private var selectedGenres: Set<String> = []
    @State private var selectedLanguages: Set<String> = []
    @State private var selectedMoods: Set<String> = []
    @State private var selectedArtistIds: Set<String> = []
    @State private var artistLookup: [String: UserRecommendationArtist] = [:]
    @State private var artistSections: [UserRecommendationArtistSection] = []
    @State private var artistsLoading = false
    @State private var artistError = false
    @State private var discoverySelection = 1
    @State private var allowExplicit = true
    @State private var isSaving = false
    @State private var reloadToken = 0

    private let genres = [
        "Pop", "Hip-Hop", "R&B", "Rock", "Alternative", "Indie",
        "Electronic", "Dance", "Latin", "Reggaeton", "Afrobeats", "K-Pop",
        "J-Pop", "Country", "Jazz", "Classical", "Metal", "Lo-Fi"
    ]

    private let languages = [
        "English", "Spanish", "French", "Portuguese", "Korean", "Japanese",
        "Hindi", "Punjabi", "Arabic", "German", "Italian", "Turkish",
        "Vietnamese", "Tagalog"
    ]

    private let moods = ["Focused", "Energetic", "Chill", "Happy", "Emotional", "Workout", "Late Night", "Party"]

    private var progress: Double { Double(step + 1) / 4 }

    private var canContinue: Bool {
        switch step {
        case 0: return !selectedGenres.isEmpty
        case 1: return !selectedLanguages.isEmpty
        case 2: return !selectedArtistIds.isEmpty
        default: return true
        }
    }

    private var discoveryPreference: Double {
        switch discoverySelection {
        case 0: return 0.2
        case 2: return 0.85
        default: return 0.5
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                header
                ScrollView {
                    VStack(alignment: .leading, spacing: AppSpacing.lg) {
                        stepContent
                    }
                    .padding(.horizontal, AppSpacing.lg)
                    .padding(.top, AppSpacing.md)
                    .padding(.bottom, 116)
                }
            }
            .background(AppTheme.background.ignoresSafeArea())
            .navigationTitle(String(localized: "Personalize Listenify"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(String(localized: "Not Now")) { dismiss() }
                        .disabled(isSaving)
                }
            }
            .safeAreaInset(edge: .bottom) { footer }
        }
        .interactiveDismissDisabled(isSaving)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            HStack {
                Text(String(localized: "Step \(step + 1) of 4"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.subtle)
                Spacer()
                if step == 2, artistsLoading {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            ProgressView(value: progress)
                .tint(AppTheme.accent)
        }
        .padding(.horizontal, AppSpacing.lg)
        .padding(.vertical, AppSpacing.sm)
    }

    @ViewBuilder
    private var stepContent: some View {
        switch step {
        case 0:
            stepIntro(
                String(localized: "What do you want to hear?"),
                String(localized: "Choose the genres that should shape your recommendations.")
            )
            selectionGrid(genres, selection: $selectedGenres)
        case 1:
            stepIntro(
                String(localized: "Which languages fit your taste?"),
                String(localized: "Artist suggestions update around the languages and genres you choose.")
            )
            selectionGrid(languages, selection: $selectedLanguages)
        case 2:
            artistStep
        default:
            tasteStep
        }
    }

    private func stepIntro(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            Text(title)
                .font(.title2.weight(.bold))
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(AppTheme.subtle)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func selectionGrid(_ options: [String], selection: Binding<Set<String>>) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: AppSpacing.sm)], spacing: AppSpacing.sm) {
            ForEach(options, id: \.self) { option in
                let selected = selection.wrappedValue.contains(option)
                Button {
                    if selected {
                        selection.wrappedValue.remove(option)
                    } else {
                        selection.wrappedValue.insert(option)
                    }
                } label: {
                    HStack(spacing: 6) {
                        if selected {
                            Image(systemName: "checkmark")
                                .font(.caption.weight(.bold))
                        }
                        Text(option)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .foregroundStyle(selected ? Color.white : AppTheme.primaryText)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(selected ? AppTheme.accent : AppTheme.card)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(selected ? Color.clear : AppTheme.separator.opacity(0.4), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var artistStep: some View {
        VStack(alignment: .leading, spacing: AppSpacing.lg) {
            stepIntro(
                String(localized: "Pick artists you love"),
                String(localized: "Choose as many as you want. These become strong personalization signals.")
            )

            if artistError && artistSections.isEmpty {
                ContentUnavailableView {
                    Label(String(localized: "Artists Unavailable"), systemImage: "wifi.exclamationmark")
                } description: {
                    Text(String(localized: "Check your connection, then try again."))
                } actions: {
                    Button(String(localized: "Retry")) { reloadToken += 1 }
                }
                .frame(minHeight: 260)
            } else if artistSections.isEmpty {
                VStack(spacing: AppSpacing.md) {
                    ProgressView()
                    Text(String(localized: "Finding artists for your taste…"))
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.subtle)
                }
                .frame(maxWidth: .infinity, minHeight: 260)
            } else {
                ForEach(artistSections) { section in
                    VStack(alignment: .leading, spacing: AppSpacing.sm) {
                        Text(section.title)
                            .font(.headline)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: AppSpacing.sm), count: 3), spacing: AppSpacing.md) {
                            ForEach(section.artists, id: \.id) { artist in
                                artistCard(artist)
                            }
                        }
                    }
                }
            }
        }
        .task(id: reloadToken) {
            await loadArtists()
        }
        .onAppear {
            if artistSections.isEmpty, !artistsLoading {
                reloadToken += 1
            }
        }
    }

    private func artistCard(_ artist: UserRecommendationArtist) -> some View {
        let selected = selectedArtistIds.contains(artist.id)
        return Button {
            if selected {
                selectedArtistIds.remove(artist.id)
            } else {
                selectedArtistIds.insert(artist.id)
                artistLookup[artist.id] = artist
            }
        } label: {
            VStack(spacing: 8) {
                ZStack(alignment: .topTrailing) {
                    Artwork(url: artist.thumbnailUrl, size: Art.card, circle: true)
                        .frame(width: 82, height: 82)
                        .overlay {
                            Circle()
                                .stroke(selected ? AppTheme.accent : Color.clear, lineWidth: 3)
                        }
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.title3)
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(Color.white, AppTheme.accent)
                            .background(Circle().fill(AppTheme.accent).padding(4))
                            .offset(x: 2, y: -2)
                    }
                }
                Text(artist.name)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.primaryText)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(height: 32, alignment: .top)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(selected ? AppTheme.accent.opacity(0.12) : Color.clear)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(artist.name))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var tasteStep: some View {
        VStack(alignment: .leading, spacing: AppSpacing.lg) {
            stepIntro(
                String(localized: "Tune your listening style"),
                String(localized: "A few final signals make recommendations feel personal from the first song.")
            )

            VStack(alignment: .leading, spacing: AppSpacing.sm) {
                Text(String(localized: "What moods do you come back to?"))
                    .font(.headline)
                selectionGrid(moods, selection: $selectedMoods)
            }

            VStack(alignment: .leading, spacing: AppSpacing.sm) {
                Text(String(localized: "How much new music do you want?"))
                    .font(.headline)
                Picker(String(localized: "Discovery"), selection: $discoverySelection) {
                    Text(String(localized: "Familiar")).tag(0)
                    Text(String(localized: "Balanced")).tag(1)
                    Text(String(localized: "New Artists")).tag(2)
                }
                .pickerStyle(.segmented)
                Text(discoveryDescription)
                    .font(.footnote)
                    .foregroundStyle(AppTheme.subtle)
            }

            Toggle(isOn: $allowExplicit) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "Allow explicit recommendations"))
                        .font(.headline)
                    Text(String(localized: "Turn this off to keep explicit songs out of automatic recommendations."))
                        .font(.footnote)
                        .foregroundStyle(AppTheme.subtle)
                }
            }
            .tint(AppTheme.accent)
            .padding(AppSpacing.md)
            .background(AppTheme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    private var discoveryDescription: String {
        switch discoverySelection {
        case 0: return String(localized: "Mostly artists and sounds you already know.")
        case 2: return String(localized: "More new artists, adjacent genres, and deeper catalog picks.")
        default: return String(localized: "A steady mix of familiar favorites and new discoveries.")
        }
    }

    private var footer: some View {
        HStack(spacing: AppSpacing.sm) {
            if step > 0 {
                Button(String(localized: "Back")) {
                    withAnimation(.easeInOut(duration: 0.2)) { step -= 1 }
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
            Button {
                if step < 3 {
                    withAnimation(.easeInOut(duration: 0.2)) { step += 1 }
                    if step == 2 { reloadToken += 1 }
                } else {
                    complete()
                }
            } label: {
                HStack {
                    if isSaving { ProgressView().controlSize(.small) }
                    Text(step == 3 ? String(localized: "Finish") : String(localized: "Continue"))
                        .font(.headline)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(AppTheme.accent)
            .disabled(!canContinue || isSaving)
        }
        .padding(.horizontal, AppSpacing.lg)
        .padding(.vertical, AppSpacing.sm)
        .background(.bar)
    }

    @MainActor
    private func loadArtists() async {
        guard step == 2, !artistsLoading else { return }
        artistsLoading = true
        artistError = false
        defer { artistsLoading = false }

        let selectedGenres = Array(self.selectedGenres).sorted().prefix(3)
        let language = Array(self.selectedLanguages).sorted().first ?? ""
        let baseGenres = selectedGenres.isEmpty ? ["Pop"] : Array(selectedGenres)
        let sections = await withTaskGroup(of: UserRecommendationArtistSection?.self) { group in
            for genre in baseGenres {
                group.addTask {
                    let query = language.isEmpty ? "top \(genre) artists" : "\(language) \(genre) artists"
                    async let primary = Self.searchArtists(query)
                    async let music = Self.searchArtists("\(genre) music")
                    async let fallback = Self.searchArtists("top \(genre) artists")
                    async let broad = Self.searchArtists("\(genre)")
                    var artists = await primary.filter { !Self.isProbablyGenericArtist(named: $0.name, genre: genre) }
                    for fallbackArtists in [await music, await fallback, await broad] where artists.count < 12 {
                        var ids = Set(artists.map(\.id))
                        for artist in fallbackArtists where ids.insert(artist.id).inserted {
                            guard !Self.isProbablyGenericArtist(named: artist.name, genre: genre) else { continue }
                            artists.append(artist)
                        }
                    }
                    guard !artists.isEmpty else { return nil }
                    return UserRecommendationArtistSection(
                        id: MusicMemorySnapshot.key(genre),
                        title: genre,
                        query: query,
                        artists: Array(artists.prefix(12))
                    )
                }
            }
            var result: [UserRecommendationArtistSection] = []
            for await section in group {
                if let section { result.append(section) }
            }
            return result.sorted { $0.title < $1.title }
        }

        guard !Task.isCancelled else { return }
        artistSections = sections
        artistError = sections.isEmpty
        for section in sections {
            for artist in section.artists {
                artistLookup[artist.id] = artist
            }
        }
    }

    nonisolated private static func isProbablyGenericArtist(named name: String, genre: String) -> Bool {
        let genericTokens: Set<String> = [
            "and", "best", "chill", "dance", "de", "electro", "electronic", "electronica",
            "elite", "gym", "hits", "house", "king", "la", "lounge", "mejor", "mix", "mixes", "music",
            "musica", "radio", "smooth", "some", "song", "songs", "techno", "top", "trance", "work"
        ]
        let normalize = { (value: String) in
            value.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { !$0.isEmpty }
        }
        let tokens = normalize(name)
        let genreTokens = Set(normalize(genre))
        guard !tokens.isEmpty else { return false }
        if Set(tokens) == genreTokens { return true }
        if tokens.count == 1 { return genericTokens.contains(tokens[0]) || genreTokens.contains(tokens[0]) }
        if tokens.contains("music") || tokens.contains("musica") { return true }
        return tokens.allSatisfy { genericTokens.contains($0) || genreTokens.contains($0) }
    }

    nonisolated private static func searchArtists(_ query: String) async -> [UserRecommendationArtist] {
        guard let page = try? await MusicCatalogSearch.shared.page(
            query,
            params: InnertubeUserMusicChoicesCatalogSource.artistsParams,
            retry: .none
        ) else { return [] }
        var seen = Set<String>()
        var artists: [UserRecommendationArtist] = []
        for result in page.results {
            guard case let .browse(item) = result, item.type == .artist, !item.browseId.isEmpty else { continue }
            guard seen.insert(item.browseId).inserted else { continue }
            artists.append(UserRecommendationArtist(
                browseId: item.browseId,
                name: item.title,
                subtitle: item.subtitle,
                thumbnailUrl: item.thumbnailUrl
            ))
        }
        return artists
    }

    private func complete() {
        guard !isSaving else { return }
        isSaving = true
        let artists = selectedArtistIds.compactMap { artistLookup[$0] }.sorted { $0.name < $1.name }
        let profile = UserRecommendationProfile(
            genres: selectedGenres.sorted(),
            languages: selectedLanguages.sorted(),
            artists: artists,
            moods: selectedMoods.sorted(),
            discoveryPreference: discoveryPreference,
            allowExplicit: allowExplicit
        )
        UserRecommendationProfileStore.shared.complete(profile)
        dismiss()
        Task(priority: .utility) {
            for genre in profile.genres {
                await MusicMemoryManager.shared.seedGenrePreference(genre, strength: 0.42)
            }
            for artist in profile.artists {
                await MusicMemoryManager.shared.seedArtistPreference(artist.name, strength: 0.48)
            }
            await MusicMemoryManager.shared.flush()
            await MusicMemoryManager.shared.refreshSnapshot()
            await UserMusicRecommendationManager.shared.seedTasteProfile(
                artistNames: profile.artists.map(\.name),
                artistIds: profile.artists.map(\.browseId),
                genres: profile.genres
            )
            async let choices = UserMusicChoicesCoordinator.shared.refresh(library: library, force: true)
            async let discovery = library.refreshPersonalizedDiscovery(force: true)
            await choices
            await discovery
        }
    }
}
