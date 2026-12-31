import OpenTuneCore
import SwiftUI

enum SearchBrowseDestination: Hashable {
    case moodStations
    case madeForYou
    case rediscover
    case smartCollections
    case offlineMixes

    @MainActor
    static func visibleSmartCollections(in library: Library, rediscover: RediscoverStore) -> [AutomaticCollection] {
        guard !rediscover.collections.isEmpty else { return library.automaticCollections }
        return library.automaticCollections.filter { $0.type != .forgottenFavorites && $0.type != .rediscover }
    }
}

struct SearchBrowseDestinationView: View {
    let destination: SearchBrowseDestination

    var body: some View {
        switch destination {
        case .moodStations: SearchBrowseMoodStationsPage()
        case .madeForYou: SearchBrowseMixesPage(kind: .madeForYou)
        case .rediscover: SearchBrowseRediscoverPage()
        case .smartCollections: SearchBrowseMixesPage(kind: .smartCollections)
        case .offlineMixes: OfflineMixListView()
        }
    }
}

private struct SearchBrowseMoodStationsPage: View {
    var body: some View {
        ScrollView {
            MoodStationsSection()
                .padding(.vertical, AppSpacing.md)
        }
        .background(AppTheme.background)
        .bottomScrollClearance()
        .navigationTitle("Mood Stations")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct SearchBrowseMixesPage: View {
    enum Kind {
        case madeForYou
        case smartCollections
    }

    @EnvironmentObject private var library: Library
    @ObservedObject private var rediscover = RediscoverStore.shared
    @State private var selectedTrackSet: TrackCollectionSelection?

    let kind: Kind

    private var title: String {
        switch kind {
        case .madeForYou: return String(localized: "Made For You")
        case .smartCollections: return String(localized: "Smart Collections")
        }
    }

    private var entries: [MixListEntry] {
        switch kind {
        case .madeForYou:
            return library.intelligentMixes.map(MixListEntry.init(mix:))
        case .smartCollections:
            return SearchBrowseDestination.visibleSmartCollections(in: library, rediscover: rediscover)
                .map(MixListEntry.init(collection:))
        }
    }

    var body: some View {
        let entries = entries
        List {
            if entries.isEmpty {
                EmptyState(
                    systemImage: kind == .madeForYou ? "sparkles.rectangle.stack" : "square.stack.3d.up",
                    title: "Nothing here yet",
                    message: "This fills in from your own library and listening history."
                )
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else {
                ForEach(entries) { entry in
                    Button {
                        Haptics.selection()
                        selectedTrackSet = TrackCollectionSelection(
                            title: entry.title,
                            subtitle: entry.subtitle,
                            songs: entry.songs
                        )
                    } label: {
                        HStack(spacing: AppSpacing.sm) {
                            SearchBrowseMixLabel(title: entry.title, subtitle: entry.subtitle, songs: entry.songs)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.forward")
                                .foregroundStyle(AppTheme.subtle)
                                .accessibilityHidden(true)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(AppTheme.background)
        .bottomScrollClearance()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $selectedTrackSet) { selection in
            NavigationStack {
                TrackCollectionDetailView(
                    title: selection.title,
                    subtitle: selection.subtitle,
                    songs: selection.songs
                )
            }
        }
        .refreshable {
            switch kind {
            case .madeForYou: await library.refreshPersonalizedDiscovery(force: true)
            case .smartCollections: await rediscover.refreshAndWait(force: true)
            }
        }
        .task {
            switch kind {
            case .madeForYou: await library.refreshPersonalizedDiscovery()
            case .smartCollections: rediscover.activate()
            }
        }
    }
}

private struct SearchBrowseRediscoverPage: View {
    @ObservedObject private var rediscover = RediscoverStore.shared

    var body: some View {
        List {
            if rediscover.collections.isEmpty {
                EmptyState(
                    systemImage: "clock.arrow.circlepath",
                    title: "Nothing here yet",
                    message: "These collections fill in from your own listening history."
                )
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else {
                ForEach(rediscover.collections) { collection in
                    NavigationLink(value: IntelligenceDestination.rediscover(collection.kind)) {
                        SearchBrowseMixLabel(title: collection.title, subtitle: collection.subtitle, songs: collection.songs)
                    }
                    .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(AppTheme.background)
        .bottomScrollClearance()
        .navigationTitle("Rediscover")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await rediscover.refreshAndWait(force: true)
        }
        .task { rediscover.activate() }
    }
}

private struct SearchBrowseMixLabel: View {
    let title: String
    let subtitle: String
    let songs: [Song]

    var body: some View {
        HStack(spacing: AppSpacing.sm) {
            SearchITunesMixCover(songs: songs)
                .frame(width: 56, height: 56)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(AppTheme.primaryText)
                    .lineLimit(1)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.subtle)
                        .lineLimit(2)
                }
                Text(songCount(songs.count))
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
