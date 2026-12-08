import Foundation

public enum SocialErrorMessage {
    public static func localized(_ error: Error) -> String {
        if let social = error as? SocialError {
            return social.errorDescription ?? fallback
        }
        if let urlError = error as? URLError {
            return message(forURLError: urlError)
        }

        let nsError = error as NSError
        if let message = message(forDomain: nsError.domain, code: nsError.code) {
            return message
        }
        if let message = message(forRawText: nsError.localizedDescription) {
            return message
        }
        let description = nsError.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        if description.isEmpty || looksTechnical(description) {
            return fallback
        }
        return description
    }

    public static let fallback = String(
        localized: "Something went wrong while talking to Listenify. Check your connection and try again."
    )

    public static func diagnosticDetail(_ error: Error) -> String {
        let nsError = error as NSError
        return "\(nsError.domain) \(nsError.code): \(nsError.localizedDescription)"
    }

    private static func message(forDomain domain: String, code: Int) -> String? {
        switch domain {
        case "FIRFirestoreErrorDomain":
            switch code {
            case 7:
                return String(localized: "Your Listenify account does not have access to that data. Sign in again, then retry.")
            case 8:
                return String(localized: "Listenify is being rate limited. Wait a moment and try again.")
            case 14:
                return String(localized: "Listenify could not reach the cloud database. Check your connection and try again.")
            case 16:
                return String(localized: "Sign in to your Listenify account to continue.")
            case 4:
                return String(localized: "The cloud database took too long to answer. Try again.")
            case 5:
                return String(localized: "That item no longer exists.")
            case 6:
                return String(localized: "That item already exists.")
            case 9:
                return String(localized: "The cloud database rejected that change. Refresh and try again.")
            case 10:
                return String(localized: "That change conflicted with another device. Try again.")
            default:
                return nil
            }
        case "FIRAuthErrorDomain":
            switch code {
            case 17995, 17999:
                return String(localized: "Listenify could not save your sign-in securely. Sign out and sign in again.")
            case 17011:
                return String(localized: "That Listenify account could not be found.")
            case 17009, 17004:
                return String(localized: "Your sign-in expired. Sign in again to continue.")
            case 17020:
                return String(localized: "No internet connection is available.")
            case 17026:
                return String(localized: "That password is too weak. Choose a stronger one.")
            default:
                return nil
            }
        default:
            return nil
        }
    }

    private static func message(forURLError error: URLError) -> String {
        switch error.code {
        case .notConnectedToInternet, .networkConnectionLost:
            return String(localized: "No internet connection is available. Reconnect and try again.")
        case .timedOut:
            return String(localized: "The request timed out. Try again.")
        case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
            return String(localized: "Listenify could not reach its servers. Check your connection and try again.")
        default:
            return String(localized: "The network request failed. Try again.")
        }
    }

    private static func message(forRawText text: String) -> String? {
        let lower = text.lowercased()
        if lower.contains("missing or insufficient permissions") || lower.contains("permission denied") || lower.contains("permission_denied") {
            return String(localized: "Your Listenify account does not have access to that data. Sign in again, then retry.")
        }
        if lower.contains("network") || lower.contains("offline") {
            return String(localized: "No internet connection is available. Reconnect and try again.")
        }
        if lower.contains("index") && lower.contains("firestore") {
            return String(localized: "Listenify could not run that search yet. Try a narrower search.")
        }
        return nil
    }

    private static func looksTechnical(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("firerest") || lower.contains("firauth") ||
            lower.contains("nsurlerrordomain") || lower.contains("nserror") ||
            lower.contains("osstatus") || lower.contains("secitem") ||
            lower.hasPrefix("the operation couldn")
    }
}
