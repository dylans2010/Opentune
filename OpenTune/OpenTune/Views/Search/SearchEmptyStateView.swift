import OpenTuneCore
import SwiftUI

struct SearchEmptyStateView: View {
    @PlayerHandle private var player
    @Environment(\.openRoute) private var openRoute

    let session: SearchSession
    let isScrolledAway: Binding<Bool>
    let runSearch: (String) -> Void

    @State private var browseShelves: [HomeShelf] = []
    @State private var selectedBrowseShelf: HomeShelf?

    var body: some View {
        List {
            SearchRecentsSection(session: session, runSearch: runSearch)
            SearchFrequentSection(session: session)
            SearchBrowseSection()
            SearchBrowseCategoriesSection(shelves: browseShelves) { shelf in
                selectedBrowseShelf = shelf
            }
            .equatable()
        }
        .searchListChrome(isScrolledAway: isScrolledAway)
        .sheet(item: $selectedBrowseShelf) { shelf in
            ShelfFullListView(title: shelf.title, items: shelf.items) { item in
                openShelfItem(item)
            }
        }
        .task {
            guard browseShelves.isEmpty else { return }
            if let cached = await MusicRepository.cachedHome(allowStale: true) {
                browseShelves = cached.shelves
                if cached.isFresh { return }
            }
            if let page = try? await MusicRepository.home() {
                browseShelves = page.shelves
            }
        }
    }

    private func openShelfItem(_ item: ShelfItem) {
        if let browseId = item.browseId {
            openRoute?(.of(browseId: browseId, title: item.title))
        } else if let song = item.song {
            player.play([song], source: SearchEntityOpener.playbackSource)
        }
    }
}

private struct SearchFrequentSection: View {
    @ObservedObject private var history = SearchHistoryStore.shared
    @State private var entities: [SearchEntity] = []

    let session: SearchSession

    var body: some View {
        Group {
            if !entities.isEmpty {
                Section("You Search for These Most") {
                    ForEach(entities) { entity in
                        SearchCompactEntityRow(entity: entity, session: session)
                            .equatable()
                    }
                }
                .listRowBackground(Color.clear)
            }
        }
        .task(id: history.entries.count) {
            entities = await SearchKit.shared.frequentSelections(limit: 5)
        }
    }
}

private struct SearchRecentsSection: View {
    @ObservedObject private var history = SearchHistoryStore.shared

    let session: SearchSession
    let runSearch: (String) -> Void

    var body: some View {
        if !history.entries.isEmpty {
            Section {
                ForEach(Array(history.entries.prefix(10))) { entry in
                    row(entry)
                        .swipeActions {
                            Button(role: .destructive) {
                                history.remove(entry)
                            } label: {
                                Label("Remove", systemImage: "xmark")
                            }
                        }
                        .listRowBackground(Color.clear)
                }
            } header: {
                HStack {
                    Text("Recent")
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    Button("Clear", role: .destructive) {
                        SearchKit.shared.clearHistory()
                    }
                    .font(.caption)
                    .tint(AppTheme.destructive)
                    .accessibilityLabel("Clear recent searches")
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ entry: SearchHistoryEntry) -> some View {
        switch entry.content {
        case let .query(text):
            Button {
                Haptics.selection()
                runSearch(text)
            } label: {
                HStack(spacing: AppSpacing.sm) {
                    Image(systemName: "clock")
                        .font(.title3)
                        .foregroundStyle(AppTheme.subtle)
                        .frame(width: 48, height: 48)
                        .accessibilityHidden(true)
                    Text(text)
                        .font(.body.weight(.medium))
                        .foregroundStyle(AppTheme.primaryText)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.left")
                        .font(.caption)
                        .foregroundStyle(AppTheme.tertiaryText)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Recent search: \(text)")
        case let .entity(entity):
            SearchCompactEntityRow(entity: entity, session: session)
                .equatable()
        }
    }
}

private struct SearchBrowseSection: View {
    @EnvironmentObject private var library: Library
    @AppStorage("discovery.personalizationEnabled") private var personalizationEnabled = true
    @ObservedObject private var rediscover = RediscoverStore.shared
    @ObservedObject private var offlineMixes = OfflineMixStore.shared

    var body: some View {
        Section {
            NavigationLink(value: SearchBrowseDestination.moodStations) {
                SearchBrowseLabel(title: "Mood Stations", systemImage: "dial.medium")
            }
            if personalizationEnabled {
                if !library.intelligentMixes.isEmpty {
                    NavigationLink(value: SearchBrowseDestination.madeForYou) {
                        SearchBrowseLabel(title: "Made For You", systemImage: "sparkles.rectangle.stack")
                    }
                }
                if !rediscover.collections.isEmpty {
                    NavigationLink(value: SearchBrowseDestination.rediscover) {
                        SearchBrowseLabel(title: "Rediscover", systemImage: "clock.arrow.circlepath")
                    }
                }
                if !SearchBrowseDestination.visibleSmartCollections(in: library, rediscover: rediscover).isEmpty {
                    NavigationLink(value: SearchBrowseDestination.smartCollections) {
                        SearchBrowseLabel(title: "Smart Collections", systemImage: "square.stack.3d.up")
                    }
                }
            }
            if !offlineMixes.mixes.isEmpty {
                NavigationLink(value: SearchBrowseDestination.offlineMixes) {
                    SearchBrowseLabel(title: "Offline Mixes", systemImage: "arrow.down.circle")
                }
            }
            NavigationLink(value: Route.radio) {
                SearchBrowseLabel(title: "Radio", systemImage: "dot.radiowaves.left.and.right")
            }
        } header: {
            Text("Browse")
                .accessibilityAddTraits(.isHeader)
        }
        .listRowBackground(Color.clear)
    }
}

private struct SearchBrowseLabel: View {
    let title: String
    let systemImage: String

    var body: some View {
        Label {
            Text(LocalizedStringKey(title))
                .font(.body.weight(.medium))
                .foregroundStyle(AppTheme.primaryText)
        } icon: {
            Image(systemName: systemImage)
                .foregroundStyle(AppTheme.textAccent)
        }
    }
}

private struct SearchBrowseCategoriesSection: View, Equatable {
    let shelves: [HomeShelf]
    let onSelect: (HomeShelf) -> Void

    nonisolated static func == (lhs: SearchBrowseCategoriesSection, rhs: SearchBrowseCategoriesSection) -> Bool {
        lhs.shelves == rhs.shelves
    }

    var body: some View {
        if !shelves.isEmpty {
            Section {
                ForEach(shelves) { shelf in
                    Button {
                        Haptics.selection()
                        onSelect(shelf)
                    } label: {
                        HStack(spacing: AppSpacing.sm) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(shelf.title)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(AppTheme.primaryText)
                                    .lineLimit(2)
                                if !shelf.strapline.isEmpty {
                                    Text(shelf.strapline)
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.subtle)
                                        .lineLimit(1)
                                }
                            }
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
            } header: {
                Text("Categories")
                    .accessibilityAddTraits(.isHeader)
            }
        }
    }
}
