import Foundation
import Observation

@MainActor
@Observable
final class DeviceLimitsManager {
    private(set) var plans: [AdminPlan] = []
    private(set) var config: [AdminPolicyConfig] = []
    private(set) var isLoading = false
    var error: String?

    func load(client: AdminAPIClient) async {
        isLoading = true
        error = nil
        defer { isLoading = false }
        do {
            let response: DeviceLimitsResponse = try await client.get("/admin/device-limits")
            plans = (response.plans ?? []).sorted { ($0.displayPriority ?? 0) < ($1.displayPriority ?? 0) }
            config = response.config ?? []
        } catch {
            self.error = error.localizedDescription
        }
    }
}
