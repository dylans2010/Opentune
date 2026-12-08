import Foundation
import OpenTuneCore

@MainActor
final class SearchSession: ObservableObject {
    @Published private(set) var snapshot = SearchResultsSnapshot.idle()
    @Published private(set) var suggestions: [SearchSuggestion] = []
    @Published private(set) var isLoadingMore = false
    @Published private(set) var loadMoreFailed = false
    @Published private(set) var category: SearchCategory = .all

    let categories: [SearchCategory]
    private(set) var text = ""

    private let kit: SearchKit
    private var generation: UInt64 = 0
    private var searchTask: Task<Void, Never>?
    private var suggestionTask: Task<Void, Never>?
    private var loadMoreTask: Task<Void, Never>?

    init(kit: SearchKit) {
        self.kit = kit
        categories = kit.configuration.enabledCategories
    }

    var trimmedText: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    var isSearching: Bool { snapshot.phase == .searching || snapshot.phase == .partial }

    func activate() {
        kit.activate()
    }

    func updateText(_ newText: String) {
        guard newText != text else { return }
        let changed = newText.trimmingCharacters(in: .whitespacesAndNewlines) != trimmedText
        text = newText
        guard changed else { return }
        startSearch(immediate: false)
        startSuggestions()
    }

    func submit(_ newText: String? = nil) {
        if let newText { text = newText }
        cancelSuggestions()
        let query = trimmedText
        guard !query.isEmpty else { return }
        kit.history.recordQuery(query)
        if snapshot.queryText != query || snapshot.category != category || snapshot.phase != .complete || !snapshot.failedSources.isEmpty {
            startSearch(immediate: true)
        }
    }

    func select(_ newCategory: SearchCategory) {
        guard newCategory != category, categories.contains(newCategory) else { return }
        category = newCategory
        startSearch(immediate: true)
    }

    func retry() {
        startSearch(immediate: true)
    }

    func recordSelection(_ entity: SearchEntity) {
        kit.history.recordSelection(entity)
        kit.learn(selection: entity, queryText: trimmedText)
    }

    func dismissSuggestions() {
        cancelSuggestions()
    }

    func loadMore() {
        guard snapshot.canLoadMore, !isLoadingMore, snapshot.phase == .complete else { return }
        isLoadingMore = true
        loadMoreFailed = false
        let generation = generation
        let coordinator = kit.coordinator
        loadMoreTask = Task { [weak self] in
            let update = await coordinator.loadMore(generation: generation)
            guard let self, !Task.isCancelled, self.generation == generation else { return }
            self.isLoadingMore = false
            if let update {
                self.apply(update)
            } else {
                self.loadMoreFailed = true
            }
        }
    }

    func reset() {
        text = ""
        cancelWork()
        generation = kit.nextGeneration()
        if snapshot.phase != .idle { snapshot = .idle(generation: generation) }
    }

    func deactivate() {
        cancelWork()
        if snapshot.phase == .searching || snapshot.phase == .partial {
            var settled = snapshot
            settled.phase = snapshot.isEmpty ? .idle : .complete
            generation = kit.nextGeneration()
            settled.generation = generation
            snapshot = settled
        }
        kit.searchDidBecomeInactive()
    }

    private func cancelWork() {
        if searchTask != nil, isSearching { SearchDiagnostics.shared.count(.cancellation) }
        searchTask?.cancel()
        searchTask = nil
        loadMoreTask?.cancel()
        loadMoreTask = nil
        isLoadingMore = false
        loadMoreFailed = false
        cancelSuggestions()
    }

    private func cancelSuggestions() {
        suggestionTask?.cancel()
        suggestionTask = nil
        if !suggestions.isEmpty { suggestions = [] }
    }

    private func startSearch(immediate: Bool) {
        if searchTask != nil, isSearching { SearchDiagnostics.shared.count(.cancellation) }
        searchTask?.cancel()
        loadMoreTask?.cancel()
        isLoadingMore = false
        loadMoreFailed = false
        generation = kit.nextGeneration()
        let query = trimmedText
        guard !query.isEmpty else {
            searchTask = nil
            snapshot = .idle(generation: generation)
            return
        }
        var pending = SearchResultsSnapshot.idle(generation: generation)
        pending.queryText = query
        pending.category = category
        pending.phase = .searching
        snapshot = pending

        let generation = generation
        let category = category
        let counts = kit.history.selectionCounts()
        let coordinator = kit.coordinator
        searchTask = Task { [weak self] in
            let delay: Duration = immediate ? .zero : await coordinator.remoteDelay(for: query, category: category)
            guard !Task.isCancelled else { return }
            let stream = coordinator.results(
                for: query, category: category, generation: generation, remoteDelay: delay, selectionCounts: counts
            )
            for await update in stream {
                guard !Task.isCancelled else { return }
                self?.apply(update)
            }
        }
    }

    private func startSuggestions() {
        suggestionTask?.cancel()
        let input = trimmedText
        guard !input.isEmpty else {
            if !suggestions.isEmpty { suggestions = [] }
            return
        }
        let history = kit.history.matching(input, limit: 3).map(\.suggestion)
        let allowsRemote = kit.governor.policy.allowsRemoteAutocomplete
        let coordinator = kit.coordinator
        let generation = generation
        suggestionTask = Task { [weak self] in
            let stream = await coordinator.suggestionStream(for: input, history: history, allowsRemote: allowsRemote)
            for await list in stream {
                guard !Task.isCancelled, let self, self.generation == generation else { return }
                if self.suggestions != list { self.suggestions = list }
            }
        }
    }

    private func apply(_ update: SearchResultsSnapshot) {
        guard update.generation == generation else {
            SearchDiagnostics.shared.count(.staleResultDropped)
            return
        }
        if update.phase == .idle, !trimmedText.isEmpty { return }
        if snapshot != update { snapshot = update }
    }
}
