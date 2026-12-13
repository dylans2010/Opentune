import Foundation
import OpenTuneCore

/// Sends the same request to a primary provider and, if it has not answered
/// within `hedgeDelay`, fires a secondary ("hedge") provider in parallel.
/// Whichever returns a usable page first wins; the loser is cancelled.
/// A primary failure before the delay lets the hedge run on.
struct SearchProviderHedger: Sendable {
    var hedgeDelay: Duration

    init(hedgeDelay: Duration = .milliseconds(400)) {
        self.hedgeDelay = hedgeDelay
    }

    struct HedgedResult: Sendable {
        var winner: SearchSourceID
        var page: SearchProviderPage
        /// True when the hedge task actually ran — a signal the primary is
        /// slower than the hedge delay (or failed outright).
        var hedgeWasUsed: Bool
    }

    private enum Outcome: Sendable {
        case success(SearchSourceID, SearchProviderPage)
        case failure(SearchSourceID, StructuredNetworkError)
    }

    func page(
        primary: any SearchProvider,
        hedge: any SearchProvider,
        request: SearchProviderRequest
    ) async throws -> HedgedResult {
        try await withThrowingTaskGroup(of: Outcome.self) { group in
            group.addTask {
                do {
                    return .success(primary.id, try await primary.search(request))
                } catch {
                    return .failure(primary.id, StructuredNetworkError.from(error))
                }
            }
            group.addTask {
                do {
                    try await Task.sleep(for: self.hedgeDelay)
                    try Task.checkCancellation()
                    return .success(hedge.id, try await hedge.search(request))
                } catch {
                    return .failure(hedge.id, StructuredNetworkError.from(error))
                }
            }
            var hedgeFired = false
            var firstError: StructuredNetworkError?
            var remaining = 2
            while remaining > 0, let outcome = try await group.next() {
                remaining -= 1
                switch outcome {
                case let .success(source, page):
                    group.cancelAll()
                    return HedgedResult(winner: source, page: page, hedgeWasUsed: hedgeFired || source == hedge.id)
                case let .failure(source, error):
                    if source == hedge.id { hedgeFired = true }
                    if error.isSearchCancellation { throw StructuredNetworkError.cancelled }
                    if let earlier = firstError {
                        // Both providers failed: surface the first failure.
                        group.cancelAll()
                        throw earlier
                    }
                    firstError = error
                }
            }
            group.cancelAll()
            throw firstError ?? StructuredNetworkError.unknown("hedged search produced no result")
        }
    }

    /// Convenience: hedge a slow network provider against the local library.
    func pageAgainstLibrary(
        remote: any SearchProvider,
        library: any SearchProvider,
        request: SearchProviderRequest
    ) async throws -> HedgedResult {
        try await page(primary: remote, hedge: library, request: request)
    }
}
