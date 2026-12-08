import Foundation
import OpenTuneCore

actor SearchProviderEngine {
    private let providers: [any SearchProvider]
    private let providersByID: [SearchSourceID: any SearchProvider]
    private let configuration: SearchConfiguration
    private let limiter = SearchProviderRateLimiter()
    private let coalescer = SearchRequestCoalescer()
    private let signature: String
    private var policy: SearchWorkloadPolicy

    init(providers: [any SearchProvider], configuration: SearchConfiguration) {
        var unique: [SearchSourceID: any SearchProvider] = [:]
        var ordered: [any SearchProvider] = []
        for provider in providers where unique[provider.id] == nil {
            unique[provider.id] = provider
            ordered.append(provider)
        }
        self.providers = ordered.filter { !$0.requiresNetwork } + ordered.filter(\.requiresNetwork)
        self.providersByID = unique
        self.configuration = configuration
        self.policy = SearchWorkloadGovernor.shared.policy
        self.signature = ordered
            .map { "\($0.id.rawValue):\($0.capabilities.rawValue)" }
            .sorted()
            .joined(separator: ",")
    }

    var providerSignature: String { signature }

    func apply(_ policy: SearchWorkloadPolicy) {
        self.policy = policy
    }

    func sources(for request: SearchProviderRequest, isOnline: Bool) -> [SearchSourceID] {
        selectedProviders(for: request, isOnline: isOnline).map(\.id)
    }

    func events(for request: SearchProviderRequest, isOnline: Bool, includingLocal: Bool = true) -> AsyncStream<SearchProviderEvent> {
        let selected = selectedProviders(for: request, isOnline: isOnline).filter { includingLocal || $0.requiresNetwork }
        let runner = makeRunner()
        return AsyncStream(bufferingPolicy: .unbounded) { continuation in
            guard !selected.isEmpty else {
                continuation.finish()
                return
            }
            let task = Task<Void, Never> {
                await runner.run(selected, request: request, continuation: continuation)
                continuation.finish()
            }
            continuation.onTermination = { termination in
                if case .cancelled = termination { SearchDiagnostics.shared.count(.cancellation) }
                task.cancel()
            }
        }
    }

    func loadMore(
        from source: SearchSourceID,
        continuation: String,
        request: SearchProviderRequest
    ) async throws -> SearchProviderPage {
        guard let provider = providersByID[source], provider.capabilities.contains(.pagination) else {
            throw StructuredNetworkError.notFound
        }
        if provider.requiresNetwork, let parked = await limiter.parkedError(for: source) {
            throw parked
        }
        do {
            return try await makeRunner().attempt(provider, retries: 0) {
                try await provider.loadMore(continuation, request: request)
            }
        } catch {
            let failure = StructuredNetworkError.from(error)
            if !failure.isSearchCancellation {
                SearchDiagnostics.shared.providerFailed(source, reason: failure.searchFailureReason)
            }
            throw failure
        }
    }

    func suggestions(for input: String) async -> [String] {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let timeout = configuration.suggestionTimeout
        var seen = Set<String>()
        var merged: [String] = []
        for provider in providers where provider.capabilities.contains(.suggestions) {
            guard !Task.isCancelled else { return [] }
            if provider.requiresNetwork, await limiter.parkedError(for: provider.id) != nil { continue }
            do {
                let list = try await withSearchTimeout(timeout) {
                    try await provider.suggestions(for: trimmed)
                }
                for suggestion in list {
                    let key = SearchText.normalizedKey(suggestion)
                    guard !key.isEmpty, seen.insert(key).inserted else { continue }
                    merged.append(suggestion)
                }
            } catch {
                let failure = StructuredNetworkError.from(error)
                if case .rateLimited = failure {
                    await limiter.recordFailure(for: provider.id, error: failure)
                }
            }
        }
        return Task.isCancelled ? [] : merged
    }

    private func makeRunner() -> SearchProviderRunner {
        SearchProviderRunner(
            limiter: limiter,
            coalescer: coalescer,
            configuration: configuration,
            maxRemoteConcurrency: max(policy.maxRemoteConcurrency, 1)
        )
    }

    private func selectedProviders(for request: SearchProviderRequest, isOnline: Bool) -> [any SearchProvider] {
        providers.filter { Self.isRelevant($0, request: request, isOnline: isOnline) }
    }

    static func isRelevant(_ provider: any SearchProvider, request: SearchProviderRequest, isOnline: Bool) -> Bool {
        if provider.requiresNetwork {
            guard isOnline, !request.isLocalOnly, !request.trimmedRemoteText.isEmpty else { return false }
        }
        return !provider.capabilities.isDisjoint(with: request.requiredCapabilities)
    }
}
