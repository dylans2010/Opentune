import OpenTuneCore
import SwiftUI

struct SearchEmptyStateView: View {
    let session: SearchSession
    let isScrolledAway: Binding<Bool>
    let runSearch: (String) -> Void

    var body: some View {
        List {
            SearchRecentsSection(session: session, runSearch: runSearch)
            SearchBrowseSection()
        }
        .searchListChrome(isScrolledAway: isScrolledAway)
    }
}

private struct SearchRecentsSection: View {
    @ObservedObject private var history = SearchHistoryStore.shared

    let session: SearchSession
    let runSearch: (String) -> Void

    var body: some View {
        if !history.entries.isEmpty {
            Section {
                ForEach(Array(history.entries.prefix(6))) { entry in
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
    @ObservedObject private var musicBrainz = MusicBrainzRuntime.shared

    var body: some View {
        Section {
            NavigationLink(value: SearchBrowseDestination.moodStations) {
                SearchBrowseLabel(title: "Mood Stations", systemImage: "dial.medium")
            }
            if musicBrainz.isEnabled {
                NavigationLink(value: MusicBrainzDestination.explorer) {
                    SearchBrowseLabel(title: "Music Explorer", systemImage: "music.note.list")
                }
                NavigationLink(value: MusicBrainzDestination.upcomingReleases) {
                    SearchBrowseLabel(title: "Upcoming Releases", systemImage: "calendar")
                }
                NavigationLink(value: MusicBrainzDestination.releaseCalendar) {
                    SearchBrowseLabel(title: "Release Calendar", systemImage: "calendar.badge.clock")
                }
                NavigationLink(value: MusicBrainzDestination.savedReleases) {
                    SearchBrowseLabel(title: "Saved Releases", systemImage: "bookmark")
                }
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
