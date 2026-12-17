import OpenTuneCore
import SwiftUI
import UIKit

@MainActor
enum PendingSearchQuery {
    private static var value: String?

    static func set(_ query: String?) {
        let trimmed = query?.trimmingCharacters(in: .whitespacesAndNewlines)
        value = trimmed?.isEmpty == false ? trimmed : nil
    }

    static func take() -> String? {
        defer { value = nil }
        return value
    }
}

struct SearchView: View {
    @Environment(\.openRoute) private var openRoute

    let focusToken: Int
    let isActive: Bool

    @StateObject private var session = SearchKit.shared.makeSession()
    @State private var query = ""
    @State private var isSearchPresented = false
    @State private var showAskForMusic = false
    @State private var isScrolledAway = false
    @State private var lastSeenFocusToken = 0
    @State private var resumesInterruptedSearch = false
    @State private var programmaticSearchFocusInProgress = false

    private var hasQuery: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        let hasQuery = hasQuery

        VStack(spacing: 0) {
            if hasQuery {
                SearchCategoryBar(categories: session.categories, selected: session.category) { category in
                    session.select(category)
                }
                .equatable()

                SearchResultsContent(
                    snapshot: session.snapshot,
                    suggestions: session.suggestions,
                    isLoadingMore: session.isLoadingMore,
                    loadMoreFailed: session.loadMoreFailed,
                    previewLimit: SearchKit.shared.configuration.sectionPreviewLimit,
                    query: query,
                    session: session,
                    isScrolledAway: $isScrolledAway,
                    runSearch: { runSearch($0) }
                )
                .equatable()
            } else {
                SearchEmptyStateView(
                    session: session,
                    isScrolledAway: $isScrolledAway,
                    runSearch: { runSearch($0) }
                )
            }
        }
        .background(AppTheme.background)
        .sheet(isPresented: $showAskForMusic) {
            GeneratePlaylistView()
        }
        .whatsNew(.search, isActive: isActive)
        .navigationTitle(isScrolledAway ? "" : "Search")
        .searchable(
            text: $query,
            isPresented: $isSearchPresented,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "Songs, albums, artists"
        )
        .background {
            SearchFieldFocusBridge(focusToken: focusToken)
                .frame(width: 0, height: 0)
        }
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .onSubmit(of: .search) {
            session.submit(query)
        }
        .toolbar {
            searchToolbar
        }
        .onReceive(NotificationCenter.default.publisher(for: .openTuneFocusSearch)) { _ in
            DispatchQueue.main.async { consumePendingQuery() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .openTuneResetSearch)) { _ in
            query = ""
            session.reset()
            session.select(.all)
            // Clearing an open keyboard can emit a temporary keyboard-hide
            // notification before the explicit refocus lands. Treat that as an
            // implementation detail, not as the user dismissing Search.
            programmaticSearchFocusInProgress = true
            isSearchPresented = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                programmaticSearchFocusInProgress = false
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            if isSearchPresented && !programmaticSearchFocusInProgress && !showAskForMusic && !self.hasQuery {
                isSearchPresented = false
            }
        }
        .onAppear {
            applyFocusTokenIfNeeded()
            if isActive {
                activateSession()
                consumePendingQuery()
            }
        }
        .onDisappear {
            deactivateSession()
        }
        .onChange(of: focusToken) { _, _ in
            applyFocusTokenIfNeeded()
        }
        .onChange(of: isActive) { _, active in
            if active {
                activateSession()
                applyFocusTokenIfNeeded()
            } else {
                deactivateSession()
                if !self.hasQuery {
                    isSearchPresented = false
                }
            }
        }
        .onChange(of: isSearchPresented) { _, presented in
            if !presented {
                query = ""
                resumesInterruptedSearch = false
                session.reset()
                session.select(.all)
            }
        }
        .onChange(of: query) { _, text in
            session.updateText(text)
        }
        .onChange(of: session.snapshot) { _, snapshot in
            CleanMusicEngine.shared.prepareSearchedSongs(cleanMusicSongs(from: snapshot))
        }
        .onChange(of: hasQuery) { _, _ in
            if isScrolledAway { isScrolledAway = false }
        }
    }

    @ToolbarContentBuilder
    private var searchToolbar: some ToolbarContent {
        if !isScrolledAway {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Haptics.selection()
                    showAskForMusic = true
                } label: {
                    MusicSparklesSymbol(size: 18)
                }
                .accessibilityLabel("Generate Playlist")
                .accessibilityIdentifier("search-ask-for-music")
            }

            ToolbarSpacer(.fixed, placement: .topBarTrailing)

            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Haptics.selection()
                    openRoute?(.radio)
                } label: {
                    Label("Radio", systemImage: "dot.radiowaves.left.and.right")
                }
                .accessibilityLabel("Radio")
                .accessibilityIdentifier("search-radio")
            }
        }
    }

    private func runSearch(_ text: String) {
        session.activate()
        isSearchPresented = true
        query = text
        session.submit(text)
    }

    private func consumePendingQuery() {
        guard let pending = PendingSearchQuery.take() else { return }
        runSearch(pending)
    }

    private func applyFocusTokenIfNeeded() {
        guard isActive, focusToken != lastSeenFocusToken else { return }
        lastSeenFocusToken = focusToken
        consumePendingQuery()
        isSearchPresented = true
    }

    private func activateSession() {
        session.activate()
        if resumesInterruptedSearch {
            resumesInterruptedSearch = false
            session.retry()
        }
    }

    private func deactivateSession() {
        if session.isSearching { resumesInterruptedSearch = true }
        session.deactivate()
    }

    private func cleanMusicSongs(from snapshot: SearchResultsSnapshot) -> [Song] {
        var songs: [Song] = []
        if let song = snapshot.topResult?.entity.song {
            songs.append(song)
        }
        for section in snapshot.sections where section.kind == .songs || section.kind == .lyrics {
            for result in section.results.prefix(6) {
                if let song = result.entity.song {
                    songs.append(song)
                }
            }
        }
        return songs
    }
}

private struct SearchFieldFocusBridge: UIViewRepresentable {
    let focusToken: Int

    func makeUIView(context: Context) -> UIView {
        UIView(frame: .zero)
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        guard focusToken != context.coordinator.lastToken else { return }
        context.coordinator.lastToken = focusToken
        for delay in [0.12, 0.38] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak uiView] in
                guard let window = uiView?.window else { return }
                Self.focusSearchField(in: window)
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var lastToken = 0
    }

    @discardableResult
    private static func focusSearchField(in view: UIView) -> Bool {
        if focusSearchBar(in: view) { return true }
        return focusTextField(in: view)
    }

    private static func focusSearchBar(in view: UIView) -> Bool {
        if let searchBar = view as? UISearchBar {
            searchBar.searchTextField.becomeFirstResponder()
            return true
        }
        for child in view.subviews where !child.isHidden && child.alpha > 0.01 {
            if focusSearchBar(in: child) { return true }
        }
        return false
    }

    private static func focusTextField(in view: UIView, matchingPromptOnly: Bool = true) -> Bool {
        if let field = view as? UITextField,
           field.isEnabled,
           let window = field.window,
           field.convert(field.bounds, to: window).intersects(window.bounds) {
            let prompt = String(localized: "Songs, albums, artists")
            if !matchingPromptOnly || field.placeholder == prompt || field.accessibilityLabel == prompt {
                field.becomeFirstResponder()
                return true
            }
        }
        for child in view.subviews where !child.isHidden && child.alpha > 0.01 {
            if focusTextField(in: child, matchingPromptOnly: matchingPromptOnly) { return true }
        }
        if view.window == nil { return false }
        guard matchingPromptOnly, view is UIWindow else { return false }
        return focusTextField(in: view, matchingPromptOnly: false)
    }
}
