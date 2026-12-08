import Foundation
import OpenTuneCore

actor SearchAutocompleteEngine {
    static let minimumRemoteInputLength = 2

    private let index: SearchIndex
    private let providers: SearchProviderEngine
    private let cache: SearchCacheStore
    private let configuration: SearchConfiguration
    private let merger = SearchSuggestionMerger()

    init(index: SearchIndex, providers: SearchProviderEngine, cache: SearchCacheStore, configuration: SearchConfiguration) {
        self.index = index
        self.providers = providers
        self.cache = cache
        self.configuration = configuration
    }

    func suggestions(for input: String, history: [SearchSuggestion], allowsRemote: Bool) -> AsyncStream<[SearchSuggestion]> {
        let work = Work(
            input: input.trimmingCharacters(in: .whitespacesAndNewlines),
            history: history,
            allowsRemote: allowsRemote,
            index: index,
            providers: providers,
            cache: cache,
            limit: max(configuration.maxSuggestions, 0),
            merger: merger
        )
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let task = Task<Void, Never> {
                await work.run(continuation)
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private struct Work: Sendable {
        let input: String
        let history: [SearchSuggestion]
        let allowsRemote: Bool
        let index: SearchIndex
        let providers: SearchProviderEngine
        let cache: SearchCacheStore
        let limit: Int
        let merger: SearchSuggestionMerger

        func run(_ continuation: AsyncStream<[SearchSuggestion]>.Continuation) async {
            guard !input.isEmpty, limit > 0 else {
                continuation.yield(Array(history.prefix(limit)))
                return
            }
            let clock = ContinuousClock()
            let start = clock.now
            let local = await index.suggestions(matching: input, limit: limit)
            guard !Task.isCancelled else { return }
            let immediate = merger.merge(input: input, history: history, local: local, provider: [], limit: limit)
            continuation.yield(immediate)
            SearchDiagnostics.shared.record(.autocomplete, duration: clock.now - start)
            guard allowsRemote,
                  input.count >= SearchAutocompleteEngine.minimumRemoteInputLength,
                  immediate.count < limit,
                  SearchWorkloadGovernor.shared.policy.allowsRemoteAutocomplete else { return }
            let completions: [String]
            if let cached = await cache.suggestions(for: input) {
                completions = cached
            } else {
                guard !Task.isCancelled else { return }
                let fetched = await providers.suggestions(for: input)
                guard !Task.isCancelled else { return }
                if !fetched.isEmpty { await cache.storeSuggestions(fetched, for: input) }
                completions = fetched
            }
            guard !Task.isCancelled, !completions.isEmpty else { return }
            let combined = merger.merge(input: input, history: history, local: local, provider: completions, limit: limit)
            if combined != immediate { continuation.yield(combined) }
        }
    }
}
