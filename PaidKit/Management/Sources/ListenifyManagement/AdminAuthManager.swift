import Foundation
import Observation

struct AdminUser: Codable, Sendable, Equatable {
    let id: String
    let email: String?
}

struct AdminSession: Codable, Sendable, Equatable {
    let accessToken: String
    let refreshToken: String
    let expiresAt: Date
    let user: AdminUser

    var isExpired: Bool { expiresAt <= Date().addingTimeInterval(60) }
}

private struct AuthTokenResponse: Decodable {
    let accessToken: String
    let refreshToken: String
    let expiresIn: Double?
    let expiresAt: Double?
    let user: AdminUser?
}

private struct AuthErrorResponse: Decodable {
    let error: String?
    let errorDescription: String?
    let msg: String?
}

enum AdminAuthError: LocalizedError {
    case notSignedIn
    case invalidCredentials(String)
    case stepUpMismatch
    case server(String)

    var errorDescription: String? {
        switch self {
        case .notSignedIn: return "Sign in with an administrator account first."
        case .invalidCredentials(let message): return message
        case .stepUpMismatch: return "The confirmation did not match the signed-in administrator."
        case .server(let message): return message
        }
    }
}

@MainActor
@Observable
final class AdminAuthManager {
    private(set) var session: AdminSession?
    var isBusy = false
    var error: String?

    private let decoder = JSONDecoder()

    init() {
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        if let data = AdminKeychain.load(),
           let stored = try? decoder.decode(AdminSession.self, from: data) {
            session = stored
        }
    }

    var isAuthenticated: Bool { session != nil }

    func signIn(email: String, password: String) async {
        let normalizedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedEmail.isEmpty, !password.isEmpty else {
            error = "Enter the administrator email and password."
            return
        }
        isBusy = true
        error = nil
        defer { isBusy = false }
        do {
            let fresh = try await requestToken(email: normalizedEmail, password: password)
            apply(fresh)
        } catch {
            self.error = error.localizedDescription
        }
    }

    func restoreIfNeeded() async {
        guard let current = session, current.isExpired else { return }
        await refreshSession()
    }

    func refreshSession() async {
        guard let current = session else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            let fresh = try await requestRefresh(refreshToken: current.refreshToken)
            apply(fresh)
            error = nil
        } catch {
            // Keep the stored session only if it is still valid; otherwise sign out.
            if current.isExpired { signOut() }
            self.error = error.localizedDescription
        }
    }

    /// Re-authenticates the same administrator with a password and returns a
    /// fresh access token for owner-only step-up actions. The fresh token
    /// replaces the stored session token after it is issued.
    func reauthenticate(password: String) async throws -> String {
        guard let current = session else { throw AdminAuthError.notSignedIn }
        guard let email = current.user.email, !email.isEmpty else {
            throw AdminAuthError.server("This session has no email address. Sign out and sign in again.")
        }
        guard !password.isEmpty else { throw AdminAuthError.server("Enter your password to confirm.") }
        let fresh = try await requestToken(email: email, password: password)
        guard fresh.user.id == current.user.id else { throw AdminAuthError.stepUpMismatch }
        apply(fresh)
        return fresh.accessToken
    }

    func signOut() {
        let token = session?.accessToken
        session = nil
        AdminKeychain.delete()
        if let token {
            Task.detached { [configuration = AdminConfiguration.current] in
                var request = URLRequest(url: configuration.authURL("logout"))
                request.httpMethod = "POST"
                request.setValue(configuration.anonKey, forHTTPHeaderField: "apikey")
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                _ = try? await URLSession.shared.data(for: request)
            }
        }
    }

    private func apply(_ fresh: AdminSession) {
        session = fresh
        if let data = try? JSONEncoder().encode(fresh) {
            try? AdminKeychain.save(data)
        }
    }

    private func requestToken(email: String, password: String) async throws -> AdminSession {
        let configuration = AdminConfiguration.current
        var request = URLRequest(url: configuration.authURL("token", query: [URLQueryItem(name: "grant_type", value: "password")]))
        request.httpMethod = "POST"
        request.setValue(configuration.anonKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["email": email, "password": password])
        return try await performAuth(request)
    }

    private func requestRefresh(refreshToken: String) async throws -> AdminSession {
        let configuration = AdminConfiguration.current
        var request = URLRequest(url: configuration.authURL("token", query: [URLQueryItem(name: "grant_type", value: "refresh_token")]))
        request.httpMethod = "POST"
        request.setValue(configuration.anonKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["refresh_token": refreshToken])
        return try await performAuth(request)
    }

    private func performAuth(_ request: URLRequest) async throws -> AdminSession {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw AdminAuthError.server("Could not reach Supabase Auth. Check your connection and try again.")
        }
        guard let http = response as? HTTPURLResponse else {
            throw AdminAuthError.server("Supabase Auth returned an invalid response.")
        }
        guard (200..<300).contains(http.statusCode) else {
            let message = (try? decoder.decode(AuthErrorResponse.self, from: data))
            let text = message?.errorDescription ?? message?.msg ?? message?.error ?? "Administrator sign-in failed."
            throw AdminAuthError.invalidCredentials(text)
        }
        let token = try decoder.decode(AuthTokenResponse.self, from: data)
        guard let user = token.user else {
            throw AdminAuthError.server("Supabase Auth did not return an administrator identity.")
        }
        let expires: Date
        if let expiresAt = token.expiresAt {
            expires = Date(timeIntervalSince1970: expiresAt)
        } else if let expiresIn = token.expiresIn {
            expires = Date().addingTimeInterval(expiresIn)
        } else {
            expires = Date().addingTimeInterval(3600)
        }
        return AdminSession(accessToken: token.accessToken, refreshToken: token.refreshToken, expiresAt: expires, user: user)
    }
}
