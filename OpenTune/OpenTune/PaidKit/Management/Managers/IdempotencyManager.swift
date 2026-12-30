import Foundation
import Observation

@MainActor
@Observable
final class IdempotencyManager {
    private(set) var records: [IdempotencyRecord] = []
    private(set) var total = 0
    private(set) var isLoading = false
    var error: String?

    func load(client: AdminAPIClient, scope: String = "", status: String = "", limit: Int = 100, offset: Int = 0) async {
        isLoading = true
        error = nil
        defer { isLoading = false }
        var query: [String: String] = ["limit": String(limit), "offset": String(offset)]
        let trimmedScope = scope.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedScope.isEmpty { query["scope"] = trimmedScope }
        if !status.isEmpty { query["status"] = status }
        do {
            let response: IdempotencyResponse = try await client.get("/admin/idempotency", query: query)
            records = response.records ?? []
            total = response.total ?? records.count
        } catch {
            self.error = error.localizedDescription
        }
    }
}
