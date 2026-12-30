import Foundation

/// Runtime configuration for the native Listenify Management app.
/// Only the Supabase publishable (anon) key is stored in the app. The admin
/// session comes from Supabase Auth and lives in the system Keychain.
struct AdminConfiguration: Sendable {
    static let defaultSupabaseURL = "https://hgsnppteyotryzcslzvt.supabase.co"
    static let defaultAnonKey = "sb_publishable_uY6mOVIs1obgOfgCtzOOvg_XIbEz50e"

    let supabaseURL: URL
    let anonKey: String

    static var current: AdminConfiguration {
        let defaults = UserDefaults.standard
        let rawURL = (defaults.string(forKey: "admin.supabase.url") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let rawKey = (defaults.string(forKey: "admin.supabase.anonKey") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let url = URL(string: rawURL.isEmpty ? defaultSupabaseURL : rawURL) ?? URL(string: defaultSupabaseURL)!
        let key = rawKey.isEmpty ? defaultAnonKey : rawKey
        return AdminConfiguration(supabaseURL: url, anonKey: key)
    }

    var apiBaseURL: URL {
        supabaseURL.appendingPathComponent("functions/v1/pk-api/v1")
    }

    func functionURL(_ name: String) -> URL {
        supabaseURL.appendingPathComponent("functions/v1/\(name)")
    }

    func authURL(_ path: String, query: [URLQueryItem] = []) -> URL {
        var url = supabaseURL.appendingPathComponent("auth/v1/\(path)")
        if !query.isEmpty {
            var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            components?.queryItems = query
            if let updated = components?.url { url = updated }
        }
        return url
    }
}
