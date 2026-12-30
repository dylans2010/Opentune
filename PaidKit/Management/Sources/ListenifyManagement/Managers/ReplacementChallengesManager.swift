import Foundation
import Observation

@MainActor
@Observable
final class ReplacementChallengesManager {
    private(set) var challenges: [ReplacementChallenge] = []
    private(set) var total = 0
    private(set) var isLoading = false
    var error: String?

    func load(client: AdminAPIClient, accountId: String = "", limit: Int = 100, offset: Int = 0) async {
        isLoading = true
        error = nil
        defer { isLoading = false }
        var query: [String: String] = ["limit": String(limit), "offset": String(offset)]
        let account = accountId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !account.isEmpty { query["account_id"] = account }
        do {
            let response: ReplacementChallengesResponse = try await client.get("/admin/replacement-challenges", query: query)
            challenges = response.challenges ?? []
            total = response.total ?? challenges.count
        } catch {
            self.error = error.localizedDescription
        }
    }
}
