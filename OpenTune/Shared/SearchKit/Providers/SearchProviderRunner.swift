import Foundation
import OpenTuneCore

struct SearchProviderRunner: Sendable {
    let limiter: SearchProviderRateLimiter
    let coalescer: SearchRequestCoalescer
    let configuration: SearchConfiguration
    let maxRemoteConcurrency: Int

    func timeout(for provider: any SearchProvider) -> Duration {
        provider.id == .radio ? configuration.radioTimeout : configuration.remoteTimeout
    }

    func run(
        _ providers: [any SearchProvider],
        request: SearchProviderRequest,
        continuation: AsyncStream<SearchProviderEvent>.Continuation
    ) async {
        let local = providers.filter { !$0.requiresNetwork }
        let remote = providers.filter(\.requiresNetwork)
        let limit = max(maxRemoteConcurrency, 1)
        await withTaskGroup(of: Bool.self) { group in
            for provider in local {
                group.addTask {
                    await deliver(provider, request: request, continuation: continuation)
                    return false
                }
            }
            var pending = remote.makeIterator()
            var started = 0
            while started < limit, let provider = pending.next() {
                started += 1
                group.addTask {
                    await deliver(provider, request: request, continuation: continuation)
                    return true
                }
            }
            while let wasRemote = await group.next() {
                if Task.isCancelled {
                    group.cancelAll()
                    continue
                }
                guard wasRemote, let provider = pending.next() else { continue }
                group.addTask {
                    await deliver(provider, request: request, continuation: continuation)
                    return true
                }
            }
        }
    }

    private func deliver(
        _ provider: any SearchProvider,
        request: SearchProviderRequest,
        continuation: AsyncStream<SearchProviderEvent>.Continuation
    ) async {
        let source = provider.id
        guard !Task.isCancelled else { return }
        do {
            let page: SearchProviderPage
            if provider.requiresNetwork {
                if let parked = await limiter.parkedError(for: source) { throw parked }
                let key = SearchRequestCoalescer.Key(source: source, request: request)
                page = try await coalescer.page(for: key) {
                    try await fetch(provider, request: request)
                }
            } else {
                page = try await fetch(provider, request: request)
            }
            guard !Task.isCancelled else { return }
            continuation.yield(.page(source, page))
        } catch {
            let failure = StructuredNetworkError.from(error)
            guard !Task.isCancelled, !failure.isSearchCancellation else { return }
            SearchDiagnostics.shared.providerFailed(source, reason: failure.searchFailureReason)
            continuation.yield(.failed(source, failure))
        }
        continuation.yield(.finished(source))
    }

    func fetch(_ provider: any SearchProvider, request: SearchProviderRequest) async throws -> SearchProviderPage {
        try await attempt(provider) {
            try await provider.search(request)
        }
    }

    func attempt<Value: Sendable>(
        _ provider: any SearchProvider,
        retries: Int = SearchProviderRateLimiter.maximumRetries,
        _ operation: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        let source = provider.id
        let isRemote = provider.requiresNetwork
        let timeout = timeout(for: provider)
        let clock = ContinuousClock()
        var attempt = 0
        while true {
            try Task.checkCancellation()
            let start = clock.now
            do {
                let value = try await withSearchTimeout(timeout, operation)
                if isRemote {
                    SearchDiagnostics.shared.record(.remoteProvider, duration: clock.now - start)
                    await limiter.recordSuccess(for: source)
                }
                return value
            } catch {
                let failure = StructuredNetworkError.from(error)
                if Task.isCancelled || failure.isSearchCancellation { throw StructuredNetworkError.cancelled }
                guard isRemote else { throw failure }
                SearchDiagnostics.shared.record(.remoteProvider, duration: clock.now - start)
                guard failure.isTransientSearchFailure, attempt < retries else {
                    await limiter.recordFailure(for: source, error: failure)
                    throw failure
                }
                do {
                    try await Task.sleep(for: SearchProviderRateLimiter.backoffDelay(forAttempt: attempt))
                } catch {
                    throw StructuredNetworkError.cancelled
                }
                attempt += 1
            }
        }
    }
}
