import Foundation
import Observation

@MainActor
@Observable
final class CredentialRegistryManager {
    private(set) var active: AdminCredential?
    private(set) var history: [AdminCredential] = []
    private(set) var configured = false
    private(set) var name = "PRODUCTION_GENERATION_KEY"
    var oneTimeSecret: String?
    var oneTimeWarning: String?
    private(set) var isLoading = false
    var error: String?

    func load(client: AdminAPIClient) async {
        isLoading = true
        error = nil
        defer { isLoading = false }
        do {
            let response: CredentialRegistryResponse = try await client.get("/admin/generation-credentials/production")
            apply(response)
        } catch {
            self.error = error.localizedDescription
        }
    }

    func create(reason: String, stepUpToken: String, client: AdminAPIClient) async {
        await mutate(action: "create", reason: reason, stepUpToken: stepUpToken, client: client)
    }

    func rotate(reason: String, stepUpToken: String, client: AdminAPIClient) async {
        await mutate(action: "rotate", reason: reason, stepUpToken: stepUpToken, client: client)
    }

    func revoke(reason: String, stepUpToken: String, client: AdminAPIClient) async {
        isLoading = true
        error = nil
        defer { isLoading = false }
        do {
            let body = ["reason": reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "revoked_by_operator" : reason]
            let _: CredentialMutationResponse = try await client.post(
                "/admin/generation-credentials/production/revoke",
                body: body,
                idempotencyKey: UUID().uuidString,
                stepUpToken: stepUpToken
            )
            oneTimeSecret = nil
            oneTimeWarning = nil
            await load(client: client)
        } catch {
            self.error = error.localizedDescription
        }
    }

    func clearOneTimeSecret() {
        oneTimeSecret = nil
        oneTimeWarning = nil
    }

    private func mutate(action: String, reason: String, stepUpToken: String, client: AdminAPIClient) async {
        isLoading = true
        error = nil
        defer { isLoading = false }
        do {
            let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
            let body = ["reason": trimmed.isEmpty ? (action == "create" ? "initial_provisioning" : "scheduled_rotation") : trimmed]
            let response: CredentialMutationResponse = try await client.post(
                "/admin/generation-credentials/production/\(action)",
                body: body,
                idempotencyKey: UUID().uuidString,
                stepUpToken: stepUpToken
            )
            oneTimeSecret = response.secret
            oneTimeWarning = response.warning
            await load(client: client)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func apply(_ response: CredentialRegistryResponse) {
        configured = response.configured ?? false
        name = response.name ?? name
        active = response.active
        history = response.history ?? []
    }
}
