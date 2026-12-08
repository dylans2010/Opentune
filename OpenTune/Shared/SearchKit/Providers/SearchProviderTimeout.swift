import Foundation
import OpenTuneCore

func withSearchTimeout<Value: Sendable>(
    _ timeout: Duration,
    _ operation: @escaping @Sendable () async throws -> Value
) async throws -> Value {
    try await withThrowingTaskGroup(of: Value.self) { group in
        group.addTask { try await operation() }
        group.addTask {
            try await Task.sleep(for: timeout)
            throw StructuredNetworkError.timeout
        }
        defer { group.cancelAll() }
        guard let first = try await group.next() else { throw StructuredNetworkError.timeout }
        return first
    }
}
