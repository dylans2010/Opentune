#if canImport(SwiftUI) && canImport(AuthenticationServices)
import AuthenticationServices
import Foundation

/// Presents Patreon OAuth with the system authentication sheet and returns
/// the app callback URL. No tokens pass through this helper.
final class PKPatreonWebAuth: NSObject, ASWebAuthenticationPresentationContextProviding, @unchecked Sendable {
    @MainActor private var activeSession: ASWebAuthenticationSession?
    @MainActor private var activeAnchor: ASPresentationAnchor?

    @MainActor
    func authenticate(url: URL, callbackURL: URL) async throws -> URL {
        guard activeSession == nil else { throw PKPatreonAuthSessionError.failed }
        guard let scheme = callbackURL.scheme?.lowercased(), !scheme.isEmpty else {
            throw PKPatreonAuthSessionError.failed
        }
        #if os(iOS) || os(visionOS)
        guard let anchor = Self.resolveAnchor() else { throw PKPatreonAuthSessionError.failed }
        activeAnchor = anchor
        #endif
        defer {
            activeSession = nil
            activeAnchor = nil
        }
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, any Error>) in
            let completion: @Sendable (URL?, (any Error)?) -> Void = { callback, error in
                if let callback {
                    continuation.resume(returning: callback)
                } else if let authError = error as? ASWebAuthenticationSessionError, authError.code == .canceledLogin {
                    continuation.resume(throwing: PKPatreonAuthSessionError.cancelled)
                } else {
                    continuation.resume(throwing: PKPatreonAuthSessionError.failed)
                }
            }
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme, completionHandler: completion)
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = true
            activeSession = session
            if !session.start() {
                activeSession = nil
                continuation.resume(throwing: PKPatreonAuthSessionError.failed)
            }
        }
    }

    @MainActor
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        #if os(iOS) || os(visionOS)
        if let activeAnchor { return activeAnchor }
        if let anchor = Self.resolveAnchor() { return anchor }
        preconditionFailure("Patreon sign-in requires a connected UIWindowScene.")
        #elseif os(macOS)
        return NSApplication.shared.keyWindow ?? NSApplication.shared.windows.first ?? ASPresentationAnchor()
        #else
        return ASPresentationAnchor()
        #endif
    }

    #if os(iOS) || os(visionOS)
    @MainActor
    private static func resolveAnchor() -> ASPresentationAnchor? {
        let connected = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let ordered = connected.sorted { lhs, rhs in
            scenePriority(lhs.activationState) < scenePriority(rhs.activationState)
        }
        let windows = ordered.flatMap(\.windows)
        if let window = windows.first(where: \.isKeyWindow) ?? windows.first { return window }
        if let scene = ordered.first { return UIWindow(windowScene: scene) }
        if let scene = UIApplication.shared.openSessions.compactMap({ $0.scene as? UIWindowScene }).first {
            return UIWindow(windowScene: scene)
        }
        return nil
    }

    @MainActor
    private static func scenePriority(_ state: UIScene.ActivationState) -> Int {
        switch state {
        case .foregroundActive: return 0
        case .foregroundInactive: return 1
        case .background: return 2
        case .unattached: return 3
        @unknown default: return 4
        }
    }
    #endif
}
#else
import Foundation

final class PKPatreonWebAuth: Sendable {
    func authenticate(url: URL, callbackURL: URL) async throws -> URL {
        throw PKPatreonAuthSessionError.failed
    }
}
#endif
