import SwiftUI

struct LWSearchView: View {
    @EnvironmentObject private var app: LWAppCoordinator

    @State private var query = ""
    @State private var results: [LCWLibraryTrack] = []
    @State private var isSearching = false
    @State private var searchTask: Task<Void, Never>?
    @State private var showCreate = false
    @AppStorage("lcw.recentSearches") private var recentStorage = ""

    init() {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let index = args.firstIndex(of: "-WSESearchQuery"), index + 1 < args.count {
            _query = State(initialValue: args[index + 1])
        }
        #endif
    }

    var body: some View {
        List {
            Section {
                LWScreenTitle(title: "Search", tint: LWPalette.neutralArtwork, alpha: 0.55, compact: true)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
            }
            Section {
                TextField("Search", text: $query)
                    .submitLabel(.search)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .onSubmit { remember(query) }
                    .accessibilityLabel("Search your music")
            }

            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                recentSection
                Section {
                    Text(app.serverStreamEnabled
                         ? "Searches your library and the music server. Tap a song to play it on this Apple Watch."
                         : "Searches the music synced to this Apple Watch. Turn on Server Stream in Settings to search new music.")
                        .font(.system(.caption2, design: .rounded))
                        .foregroundStyle(LWPalette.secondaryText)
                }
            } else if isSearching && results.isEmpty {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("Searching")
                        .font(.system(.footnote, design: .rounded))
                }
                .listRowBackground(Color.clear)
            } else if results.isEmpty {
                LWEmptyState(
                    symbol: "magnifyingglass",
                    title: "No Results",
                    message: app.serverStreamEnabled
                        ? "No library or server results for \"\(query)\"."
                        : "Nothing in this Apple Watch library matches \"\(query)\"."
                )
                .listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(results) { item in
                        LWTrackRow(track: item.track, queueSongIDs: results.map(\.id))
                    }
                } header: {
                    Text("\(results.count) results")
                }
            }
        }
        .listStyle(.carousel)
        .navigationTitle("")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    LWHaptics.tap()
                    showCreate = true
                } label: {
                    Image(systemName: "text.badge.plus")
                }
                .accessibilityLabel("Create playlist")
            }
        }
        .sheet(isPresented: $showCreate) {
            NavigationStack {
                LWPlaylistEditorView(playlistID: nil)
            }
        }
        .onChange(of: query) { newValue in
            scheduleSearch(for: newValue)
        }
        .onAppear {
            if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                scheduleSearch(for: query)
            }
        }
        .onDisappear { searchTask?.cancel() }
    }

    @ViewBuilder
    private var recentSection: some View {
        if !recentTerms.isEmpty {
            Section {
                ForEach(recentTerms, id: \.self) { term in
                    Button {
                        LWHaptics.tap()
                        query = term
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.caption2)
                                .foregroundStyle(LWPalette.secondaryText)
                            Text(term)
                                .font(.system(.footnote, design: .rounded))
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Search for \(term) again")
                }
            } header: {
                Text("Recent")
            }
        }
    }

    private var recentTerms: [String] {
        recentStorage
            .split(separator: "\n")
            .map(String.init)
            .filter { !$0.isEmpty }
    }

    /// Short debounce. The previous task is cancelled so an older query can
    /// never replace a newer one.
    private func scheduleSearch(for term: String) {
        searchTask?.cancel()
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else {
            results = []
            isSearching = false
            return
        }
        isSearching = true
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 140_000_000)
            guard !Task.isCancelled else { return }
            let local = app.library.tracks.filter { matches($0, term: trimmed) }
            guard !Task.isCancelled else { return }
            if !local.isEmpty {
                results = local
                isSearching = false
            }
            var combined = local
            if app.serverStreamEnabled {
                let server = await app.searchServer(term: trimmed)
                guard !Task.isCancelled else { return }
                let existing = Set(combined.map(\.id))
                combined.append(contentsOf: server.filter { !existing.contains($0.id) })
            }
            results = combined
            isSearching = false
        }
    }

    private func matches(_ item: LCWLibraryTrack, term: String) -> Bool {
        let track = item.track
        return track.title.lowercased().contains(term)
            || track.artist.lowercased().contains(term)
            || track.album.lowercased().contains(term)
            || item.playlists.contains { $0.lowercased().contains(term) }
    }

    private func remember(_ term: String) {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return }
        var terms = recentTerms.filter { $0.caseInsensitiveCompare(trimmed) != .orderedSame }
        terms.insert(trimmed, at: 0)
        recentStorage = terms.prefix(8).joined(separator: "\n")
    }
}
