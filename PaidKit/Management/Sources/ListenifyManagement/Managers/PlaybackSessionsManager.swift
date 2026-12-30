import Foundation
import Observation

@MainActor
@Observable
final class PlaybackSessionsManager {
    private(set) var sessions: [PlaybackSession] = []
    private(set) var total = 0
    private(set) var isLoading = false
    var error: String?

    func load(client: AdminAPIClient, accountId: String = "", status: String = "", limit: Int = 100, offset: Int = 0) async {
        isLoading = true
        error = nil
        defer { isLoading = false }
        var query: [String: String] = ["limit": String(limit), "offset": String(offset)]
        let account = accountId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !account.isEmpty { query["account_id"] = account }
        if !status.isEmpty { query["status"] = status }
        do {
            let response: PlaybackSessionsResponse = try await client.get("/admin/security/sessions", query: query)
            sessions = response.sessions ?? []
            total = response.total ?? sessions.count
        } catch {
            self.error = error.localizedDescription
        }
    }

    func revoke(_ session: PlaybackSession, reason: String, client: AdminAPIClient) async -> String? {
        error = nil
        do {
            let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
            let body = ["reason": trimmed.isEmpty ? "revoked_by_admin" : trimmed]
            let _: AdminSimpleResponse = try await client.post(
                "/admin/security/sessions/\(session.id.adminPathEncoded)/revoke",
                body: body,
                idempotencyKey: UUID().uuidString
            )
            if sessions.contains(where: { $0.id == session.id }) {
                await load(client: client, accountId: session.accountId ?? "", status: "")
            } else {
                await load(client: client)
            }
            return indexMessage(session.id)
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    private func indexMessage(_ id: String) -> String {
        "Playback session \(AdminFormat.short(id)) revoked."
    }
}
