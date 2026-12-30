import Foundation

/// Resolves the permanent Listenify account identifier (the immutable Auth0
/// subject) and a fresh auth token from the existing authentication stack.
@MainActor
final class PKAccountResolver {
    var accountIDProvider: (@MainActor () -> String?)?
    var tokenProvider: (@MainActor () async throws -> String)?

    var accountID: String? {
        guard let raw = accountIDProvider?() else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    var isAuthenticated: Bool { accountID != nil }

    func freshToken() async throws -> String {
        guard let tokenProvider else { throw PKError.authenticationRequired }
        do {
            let token = try await tokenProvider().trimmingCharacters(in: .whitespacesAndNewlines)
            guard !token.isEmpty else { throw PKError.authenticationRequired }
            return token
        } catch let error as PKError {
            throw error
        } catch {
            throw PKError.authenticationRequired
        }
    }
}
