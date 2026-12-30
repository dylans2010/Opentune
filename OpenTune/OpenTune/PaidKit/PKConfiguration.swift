import Foundation

/// Runtime configuration for PaidKit. Only the Supabase publishable (anon)
/// key is ever embedded in the app — never a service-role key or secret.
struct PKConfiguration: Sendable {
    let supabaseURL: URL
    let supabaseAnonKey: String
    let snapshotPublicKey: Data
    let offlineValidityHours: Int
    /// External Patreon management links stay off unless distribution allows them.
    let patreonManagementEnabled: Bool

    static let fallbackSupabaseURL = "https://hgsnppteyotryzcslzvt.supabase.co"
    static let fallbackSupabaseAnonKey = "sb_publishable_uY6mOVIs1obgOfgCtzOOvg_XIbEz50e"

    static func load(from bundle: Bundle = .main) -> PKConfiguration {
        let info = bundle.infoDictionary ?? [:]
        let rawURL = (info["PKSUPABASEURL"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawKey = (info["PKSUPABASEANONKEY"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let urlString = (rawURL?.isEmpty == false ? rawURL! : fallbackSupabaseURL)
        let url = URL(string: urlString) ?? URL(string: fallbackSupabaseURL)!
        let key = (rawKey?.isEmpty == false ? rawKey! : fallbackSupabaseAnonKey)
        let publicKey = Data(base64Encoded: PKConstants.snapshotPublicKeyRawBase64) ?? Data()
        let hours = (info["PKOFFLINEVALIDITYHOURS"] as? Int) ?? PKConstants.defaultOfflineValidityHours
        let managementEnabled = (info["PKPATREONMANAGEMENTENABLED"] as? Bool) ?? false
        return PKConfiguration(
            supabaseURL: url,
            supabaseAnonKey: key,
            snapshotPublicKey: publicKey,
            offlineValidityHours: max(1, min(720, hours)),
            patreonManagementEnabled: managementEnabled
        )
    }

    static let shared = PKConfiguration.load()

    func functionURL(_ name: String) -> URL {
        supabaseURL.appendingPathComponent("functions/v1/\(name)")
    }

    var realtimeWebSocketURL: URL? {
        var components = URLComponents(url: supabaseURL, resolvingAgainstBaseURL: false)
        components?.scheme = supabaseURL.scheme == "http" ? "ws" : "wss"
        components?.path = "/realtime/v1/websocket"
        components?.queryItems = [
            URLQueryItem(name: "apikey", value: supabaseAnonKey),
            URLQueryItem(name: "vsn", value: "1.0.0"),
        ]
        return components?.url
    }
}
