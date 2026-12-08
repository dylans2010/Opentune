import Foundation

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
