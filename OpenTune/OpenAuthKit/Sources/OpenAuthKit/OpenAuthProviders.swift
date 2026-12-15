import Foundation
#if canImport(SwiftUI)
import SwiftUI
#endif

/// A social identity provider that can be offered as a dedicated sign-in
/// option. Each case maps to an Auth0 social connection name; the connection
/// must be enabled in the Auth0 dashboard (Authentication → Social) for the
/// button to succeed — otherwise Universal Login shows an error for it.
public enum OpenAuthProvider: String, Sendable, CaseIterable, Codable, Identifiable {
    case apple
    case google
    case github
    case facebook
    case microsoft
    case twitter
    case linkedin

    public var id: String { rawValue }

    /// The Auth0 connection name passed to `/authorize` via `connection=`.
    public var connection: String {
        switch self {
        case .apple: return "apple"
        case .google: return "google-oauth2"
        case .github: return "github"
        case .facebook: return "facebook"
        case .microsoft: return "windowslive"
        case .twitter: return "twitter"
        case .linkedin: return "linkedin"
        }
    }

    public var title: String {
        switch self {
        case .apple: return "Apple"
        case .google: return "Google"
        case .github: return "GitHub"
        case .facebook: return "Facebook"
        case .microsoft: return "Microsoft"
        case .twitter: return "X"
        case .linkedin: return "LinkedIn"
        }
    }

    /// An SF Symbol for the brand when one exists.
    public var systemImage: String? {
        switch self {
        case .apple: return "apple.logo"
        default: return nil
        }
    }

    /// Short brand mark rendered when no SF Symbol exists.
    public var badge: String {
        switch self {
        case .apple: return ""
        case .google: return "G"
        case .github: return "GH"
        case .facebook: return "f"
        case .microsoft: return "M"
        case .twitter: return "X"
        case .linkedin: return "in"
        }
    }
}

extension OpenAuthUser {
    /// The Auth0 identity provider that issued this identity, taken from the
    /// `sub` prefix (e.g. `google-oauth2` for `google-oauth2|123`, `auth0`
    /// for database users).
    public var provider: String? {
        id.split(separator: "|", maxSplits: 1).first.map(String.init)
    }
}

#if canImport(SwiftUI)
/// "Continue with …" buttons for every provider configured in
/// `Auth0.plist`'s `SocialProviders` key (or the default set). Each button
/// jumps straight to that Auth0 social connection.
public struct OpenAuthProviderButtons: View {
    @EnvironmentObject private var authManager: OpenAuthManager
    public var showsDivider: Bool

    public init(showsDivider: Bool = true) {
        self.showsDivider = showsDivider
    }

    private var providers: [OpenAuthProvider] {
        authManager.enabledProviders
    }

    private var isSigningIn: Bool {
        authManager.state == .signingIn
    }

    public var body: some View {
        if !providers.isEmpty {
            VStack(spacing: 10) {
                if showsDivider {
                    HStack(spacing: 10) {
                        dividerLine
                        Text("or continue with")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        dividerLine
                    }
                }
                ForEach(providers) { provider in
                    providerButton(provider)
                }
            }
        }
    }

    private var dividerLine: some View {
        Rectangle()
            .fill(.secondary.opacity(0.3))
            .frame(height: 1)
            .frame(maxWidth: .infinity)
    }

    private func providerButton(_ provider: OpenAuthProvider) -> some View {
        Button {
            Task { await authManager.signIn(with: provider) }
        } label: {
            HStack(spacing: 10) {
                providerMark(provider)
                Text("Continue with \(provider.title)")
                    .fontWeight(.medium)
                Spacer()
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .disabled(isSigningIn)
    }

    private func providerMark(_ provider: OpenAuthProvider) -> some View {
        Group {
            if let systemImage = provider.systemImage {
                Image(systemName: systemImage)
            } else {
                Text(provider.badge)
                    .font(.system(.subheadline, design: .rounded).bold())
            }
        }
        .frame(width: 22, height: 22)
    }
}
#endif
