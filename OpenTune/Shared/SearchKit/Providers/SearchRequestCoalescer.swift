import Foundation
import OpenTuneCore

actor SearchRequestCoalescer {
    struct Key: Hashable, Sendable {
        var source: SearchSourceID
        var text: String
        var category: SearchCategory
        var listKind: SearchEntityKind?
        var limit: Int

        init(source: SearchSourceID, request: SearchProviderRequest) {
            self.source = source
            let remote = SearchText.exactKey(request.remoteText)
            self.text = remote + "\u{1F}" + request.query.normalized
            self.category = request.category
            self.listKind = request.intent.listKind
            self.limit = request.limit
        }
    }

    private struct Entry {
        var token: UUID
        var task: Task<Void, Never>
        var waiters: [UUID: CheckedContinuation<SearchProviderPage, any Error>]
    }

    private var inflight: [Key: Entry] = [:]

    var inflightCount: Int { inflight.count }

    func page(
        for key: Key,
        operation: @escaping @Sendable () async throws -> SearchProviderPage
    ) async throws -> SearchProviderPage {
        let waiter = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                register(continuation, waiter: waiter, key: key, operation: operation)
            }
        } onCancel: {
            Task { await self.abandon(waiter, key: key) }
        }
    }

    private func register(
        _ continuation: CheckedContinuation<SearchProviderPage, any Error>,
        waiter: UUID,
        key: Key,
        operation: @escaping @Sendable () async throws -> SearchProviderPage
    ) {
        guard !Task.isCancelled else {
            continuation.resume(throwing: CancellationError())
            return
        }
        if var entry = inflight[key] {
            entry.waiters[waiter] = continuation
            inflight[key] = entry
            SearchDiagnostics.shared.count(.coalescedRequest)
            return
        }
        let token = UUID()
        let task = Task<Void, Never> { [weak self] in
            let result: Result<SearchProviderPage, any Error>
            do {
                result = .success(try await operation())
            } catch {
                result = .failure(error)
            }
            await self?.finish(key, token: token, result: result)
        }
        inflight[key] = Entry(token: token, task: task, waiters: [waiter: continuation])
    }

    private func finish(_ key: Key, token: UUID, result: Result<SearchProviderPage, any Error>) {
        guard let entry = inflight[key], entry.token == token else { return }
        inflight[key] = nil
        for continuation in entry.waiters.values {
            continuation.resume(with: result)
        }
    }

    private func abandon(_ waiter: UUID, key: Key) {
        guard var entry = inflight[key], let continuation = entry.waiters.removeValue(forKey: waiter) else { return }
        continuation.resume(throwing: CancellationError())
        if entry.waiters.isEmpty {
            entry.task.cancel()
            inflight[key] = nil
        } else {
            inflight[key] = entry
        }
    }
}
