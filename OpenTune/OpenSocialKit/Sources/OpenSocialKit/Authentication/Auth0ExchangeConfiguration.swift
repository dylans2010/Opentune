import Foundation

/// Resolves the HTTPS endpoint that exchanges an Auth0 ID token for a Firebase
/// custom token.
///
/// The endpoint is hosted outside Firebase Functions so the project can stay on
/// the Spark plan. `Auth0.plist` may override it with an `ExchangeURL` entry;
/// otherwise the production deployment is used.
enum Auth0ExchangeConfiguration {
    static let productionURL = URL(string: "https://opentune-auth0-exchange.vercel.app/api/exchange")!

    static func url(in bundle: Bundle = .main) -> URL {
        guard let plistURL = bundle.url(forResource: "Auth0", withExtension: "plist"),
              let dictionary = NSDictionary(contentsOf: plistURL),
              let raw = dictionary["ExchangeURL"] as? String,
              let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            return productionURL
        }
        return url
    }
}
