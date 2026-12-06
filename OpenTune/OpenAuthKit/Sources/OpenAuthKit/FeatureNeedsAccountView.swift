#if canImport(SwiftUI)
import SwiftUI

/// Prompt displayed when a user opens an account-gated feature while signed out.
public struct FeatureNeedsAccountView: View {
    public let featureName: String
    public let systemImage: String
    public let detailText: String?

    @State private var showingAccountBoard = false

    public init(
        featureName: String,
        systemImage: String = "person.crop.circle.badge.plus",
        detailText: String? = nil
    ) {
        self.featureName = featureName
        self.systemImage = systemImage
        self.detailText = detailText
    }

    /// Exact title string required for account-gated features.
    public nonisolated static func title(for featureName: String) -> String {
        "\(featureName) needs you to have a OpenTunes account."
    }

    /// Default detail copy shown beneath the title when no custom `detailText` is supplied.
    public nonisolated static func defaultDetailText(for featureName: String) -> String {
        "Sign in or create an OpenTunes account to use \(featureName). You can keep listening to your local library without an account."
    }

    private var resolvedDetailText: String {
        if let detailText, !detailText.isEmpty {
            return detailText
        }
        return Self.defaultDetailText(for: featureName)
    }

    public var body: some View {
        VStack(spacing: 20) {
            Spacer(minLength: 24)

            Image(systemName: systemImage)
                .font(.system(size: 48, weight: .regular))
                .foregroundStyle(.tint)
                .padding(20)
                .background(.regularMaterial, in: Circle())

            VStack(spacing: 10) {
                Text(Self.title(for: featureName))
                    .font(.title3.bold())
                    .multilineTextAlignment(.center)

                Text(resolvedDetailText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: 380)

            Button {
                showingAccountBoard = true
            } label: {
                Text("Sign In or Create Account")
                    .fontWeight(.semibold)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.top, 4)

            Spacer(minLength: 24)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(isPresented: $showingAccountBoard) {
            OpenTuneAccountBoard(featureContext: featureName)
        }
    }
}

/// Convenience wrapper that renders `content` when authenticated, or `FeatureNeedsAccountView` when signed out.
public struct OpenAuthGate<Content: View>: View {
    @EnvironmentObject private var authManager: OpenAuthManager

    public let featureName: String
    public let systemImage: String
    public let detailText: String?
    private let content: () -> Content

    public init(
        featureName: String,
        systemImage: String = "person.crop.circle.badge.plus",
        detailText: String? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.featureName = featureName
        self.systemImage = systemImage
        self.detailText = detailText
        self.content = content
    }

    public var body: some View {
        if authManager.isAuthenticated {
            content()
        } else {
            FeatureNeedsAccountView(
                featureName: featureName,
                systemImage: systemImage,
                detailText: detailText
            )
        }
    }
}
#endif
