import Foundation
import Observation

@MainActor
@Observable
final class DeviceRegistryManager {
    private(set) var registrations: [DeviceRegistration] = []
    private(set) var challenges: [DeviceChallenge] = []
    private(set) var bindings: [DeviceBinding] = []
    private(set) var registrationsTotal = 0
    private(set) var challengesTotal = 0
    private(set) var bindingsTotal = 0
    private(set) var isLoading = false
    var error: String?

    func load(client: AdminAPIClient, accountId: String = "", status: String = "", limit: Int = 100) async {
        isLoading = true
        error = nil
        defer { isLoading = false }
        var query: [String: String] = ["limit": String(limit)]
        let account = accountId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !account.isEmpty { query["account_id"] = account }
        if !status.isEmpty { query["status"] = status }
        do {
            let response: DeviceRegistryResponse = try await client.get("/admin/devices", query: query)
            registrations = response.registrations ?? []
            challenges = response.challenges ?? []
            bindings = response.bindings ?? []
            registrationsTotal = response.registrationsTotal ?? registrations.count
            challengesTotal = response.challengesTotal ?? challenges.count
            bindingsTotal = response.bindingsTotal ?? bindings.count
        } catch {
            self.error = error.localizedDescription
        }
    }

    func removeBinding(_ binding: DeviceBinding, reason: String, client: AdminAPIClient) async -> String? {
        guard let accountId = binding.accountId, !accountId.isEmpty else {
            error = "This binding has no account identifier."
            return nil
        }
        error = nil
        do {
            let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
            let body = ["reason": trimmed.isEmpty ? "removed_by_admin" : trimmed]
            let response: DeviceActionResponse = try await client.post(
                "/admin/members/\(accountId.adminPathEncoded)/devices/\(binding.id.adminPathEncoded)/remove",
                body: body,
                idempotencyKey: UUID().uuidString
            )
            await load(client: client, accountId: accountId)
            let revoked = response.sessionsRevoked ?? 0
            return "Device removed. \(revoked) playback session\(revoked == 1 ? "" : "s") revoked."
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }
}
