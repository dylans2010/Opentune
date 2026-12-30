import Foundation
import Observation

@MainActor
@Observable
final class FulfillmentsManager {
    private(set) var fulfillments: [Fulfillment] = []
    private(set) var total = 0
    private(set) var detail: Fulfillment?
    private(set) var detailBindings: [DeviceBinding] = []
    private(set) var isLoading = false
    var error: String?
    var oneTimeKey: IssuedKeyPayload?
    var oneTimeWarning: String?

    func load(client: AdminAPIClient, accountId: String = "", status: String = "", limit: Int = 100, offset: Int = 0) async {
        isLoading = true
        error = nil
        defer { isLoading = false }
        var query: [String: String] = ["limit": String(limit), "offset": String(offset)]
        if !accountId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { query["account_id"] = accountId }
        if !status.isEmpty { query["status"] = status }
        do {
            let response: FulfillmentListResponse = try await client.get("/admin/fulfillments", query: query)
            fulfillments = response.fulfillments ?? []
            total = response.total ?? fulfillments.count
        } catch {
            self.error = error.localizedDescription
        }
    }

    func loadDetail(id: String, client: AdminAPIClient) async {
        isLoading = true
        error = nil
        defer { isLoading = false }
        do {
            let response: FulfillmentDetailResponse = try await client.get("/admin/fulfillments/\(id.adminPathEncoded)")
            detail = response.fulfillment
            detailBindings = response.deviceBindings ?? []
        } catch {
            self.error = error.localizedDescription
        }
    }

    func reconcile(id: String, client: AdminAPIClient) async -> String? {
        error = nil
        do {
            let response: FulfillmentActionResponse = try await client.post(
                "/admin/fulfillments/\(id.adminPathEncoded)/reconcile",
                idempotencyKey: UUID().uuidString
            )
            if let reconcile = response.reconcile {
                return "Status: \(reconcile.status ?? "—") · entitlement: \(reconcile.entitlementAction ?? "unchanged")"
            }
            return response.message ?? "Fulfillment reconciled."
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    func retry(id: String, client: AdminAPIClient) async -> String? {
        error = nil
        do {
            let response: FulfillmentActionResponse = try await client.post(
                "/admin/fulfillments/\(id.adminPathEncoded)/retry",
                idempotencyKey: UUID().uuidString
            )
            if response.alreadyIssued == true {
                return "A key was already issued for this fulfillment. The full key cannot be shown again."
            }
            if let key = response.key {
                oneTimeKey = key
                oneTimeWarning = response.warning
                return "A new key was issued. Copy it now; it is not shown again."
            }
            return response.message ?? "Fulfillment retry completed."
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    func clearOneTimeKey() {
        oneTimeKey = nil
        oneTimeWarning = nil
    }
}
