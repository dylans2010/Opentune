import Foundation
import Observation

@MainActor
@Observable
final class SecurityEventsManager {
    private(set) var events: [SecurityEvent] = []
    private(set) var total = 0
    private(set) var isLoading = false
    var error: String?

    func load(client: AdminAPIClient, severity: String = "", accountId: String = "", limit: Int = 100, offset: Int = 0) async {
        isLoading = true
        error = nil
        defer { isLoading = false }
        var query: [String: String] = ["limit": String(limit), "offset": String(offset)]
        if !severity.isEmpty { query["severity"] = severity }
        let account = accountId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !account.isEmpty { query["account_id"] = account }
        do {
            let response: SecurityEventsResponse = try await client.get("/admin/security/events", query: query)
            events = response.events ?? []
            total = response.total ?? events.count
        } catch {
            self.error = error.localizedDescription
        }
    }

    func review(_ event: SecurityEvent, status: String, client: AdminAPIClient) async -> String? {
        error = nil
        do {
            let response: SecurityEventReviewResponse = try await client.post(
                "/admin/security/events/\(event.id)/review",
                body: ["reviewStatus": status],
                idempotencyKey: UUID().uuidString
            )
            if let updated = response.event, let index = events.firstIndex(where: { $0.id == updated.id }) {
                events[index] = updated
            }
            return "Security event marked \(status)."
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }
}
