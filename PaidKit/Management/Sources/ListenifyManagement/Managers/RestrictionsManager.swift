import Foundation
import Observation

@MainActor
@Observable
final class RestrictionsManager {
    private(set) var restrictions: [AccountRestriction] = []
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
            let response: RestrictionsResponse = try await client.get("/admin/security/restrictions", query: query)
            restrictions = response.restrictions ?? []
            total = response.total ?? restrictions.count
        } catch {
            self.error = error.localizedDescription
        }
    }

    func restrict(accountId: String, type: String, reason: String, client: AdminAPIClient) async -> String? {
        let account = accountId.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !account.isEmpty, !trimmedReason.isEmpty else {
            error = "Enter an account identifier and a reason."
            return nil
        }
        error = nil
        do {
            let body = ["reason": trimmedReason, "restrictionType": type.isEmpty ? "manual_review" : type]
            let _: RestrictionActionResponse = try await client.post(
                "/admin/security/accounts/\(account.adminPathEncoded)/restrict",
                body: body,
                idempotencyKey: UUID().uuidString
            )
            await load(client: client, accountId: account)
            return "Account restricted."
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    func restore(accountId: String, reason: String, client: AdminAPIClient) async -> String? {
        let account = accountId.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !account.isEmpty, !trimmedReason.isEmpty else {
            error = "Enter an account identifier and a reason."
            return nil
        }
        error = nil
        do {
            let _: RestrictionActionResponse = try await client.post(
                "/admin/security/accounts/\(account.adminPathEncoded)/restore",
                body: ["reason": trimmedReason],
                idempotencyKey: UUID().uuidString
            )
            await load(client: client, accountId: account)
            return "Account restriction restored."
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }
}
