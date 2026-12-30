import Foundation
import Observation

@MainActor
@Observable
final class JobsManager {
    private(set) var jobs: [AdminJob] = []
    private(set) var total = 0
    private(set) var selectedJob: AdminJob?
    private(set) var isLoading = false
    var error: String?

    func load(client: AdminAPIClient, status: String = "", limit: Int = 100, offset: Int = 0) async {
        isLoading = true
        error = nil
        defer { isLoading = false }
        var query: [String: String] = ["limit": String(limit), "offset": String(offset)]
        if !status.isEmpty { query["status"] = status }
        do {
            let response: JobsResponse = try await client.get("/admin/jobs", query: query)
            jobs = response.jobs ?? []
            total = response.total ?? jobs.count
        } catch {
            self.error = error.localizedDescription
        }
    }

    func loadDetail(id: String, client: AdminAPIClient) async {
        error = nil
        do {
            let response: JobDetailResponse = try await client.get("/admin/jobs/\(id.adminPathEncoded)")
            selectedJob = response.job
        } catch {
            self.error = error.localizedDescription
        }
    }
}
