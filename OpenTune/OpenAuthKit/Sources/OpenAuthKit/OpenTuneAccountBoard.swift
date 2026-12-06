#if canImport(SwiftUI)
import SwiftUI

/// Native SwiftUI authentication board for signing into or creating an OpenTunes account via Auth0.
public struct OpenTuneAccountBoard: View {
    @EnvironmentObject private var authManager: OpenAuthManager
    @Environment(\.dismiss) private var dismiss

    public let featureContext: String?
    public var onAuthenticated: (() -> Void)?

    public init(
        featureContext: String? = nil,
        onAuthenticated: (() -> Void)? = nil
    ) {
        self.featureContext = featureContext
        self.onAuthenticated = onAuthenticated
    }

    private struct Benefit: Identifiable {
        let id: String
        let icon: String
        let title: String
        let subtitle: String
    }

    private static let benefits: [Benefit] = [
        Benefit(
            id: "shared-playlists",
            icon: "music.note.list",
            title: "Shared & Collaborative Playlists",
            subtitle: "Share playlists with friends and build tracklists together."
        ),
        Benefit(
            id: "messages",
            icon: "bubble.left.and.bubble.right.fill",
            title: "Messages & Blend",
            subtitle: "Send songs directly and blend your taste with friends."
        ),
        Benefit(
            id: "music-rooms",
            icon: "person.3.fill",
            title: "Music Rooms & Group Discovery",
            subtitle: "Listen together in real time and discover what your circle plays."
        ),
        Benefit(
            id: "synced-profile",
            icon: "person.crop.circle.badge.checkmark",
            title: "Synced Profile",
            subtitle: "Keep your OpenTunes identity and social features synced across devices."
        )
    ]

    private var isSigningIn: Bool {
        authManager.state == .signingIn
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    headerSection
                    benefitsSection
                    errorSection
                    actionButtonsSection
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
                .frame(maxWidth: 460)
                .frame(maxWidth: .infinity)
            }
            .background(backgroundStyle)
            .toolbar {
                #if os(iOS)
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .disabled(isSigningIn)
                }
                #else
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        dismiss()
                    }
                    .disabled(isSigningIn)
                }
                #endif
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, idealWidth: 460, minHeight: 520, idealHeight: 560)
        #endif
        .onChange(of: authManager.isAuthenticated) { _, authenticated in
            if authenticated {
                onAuthenticated?()
                dismiss()
            }
        }
    }

    private var headerSection: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(.tint.opacity(0.14))
                    .frame(width: 72, height: 72)

                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: 36, weight: .semibold))
                    .foregroundStyle(.tint)
            }
            .padding(.top, 8)

            Text("OpenTunes Account")
                .font(.title2.bold())
                .multilineTextAlignment(.center)

            if let featureContext, !featureContext.isEmpty {
                Text("Sign in or create an account to use \(featureContext) and unlock all social features.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            } else {
                Text("Sign in or create an account to connect with friends across OpenTunes.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private var benefitsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Self.benefits) { benefit in
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: benefit.icon)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.tint)
                        .frame(width: 28, height: 28)
                        .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                    VStack(alignment: .leading, spacing: 2) {
                        Text(benefit.title)
                            .font(.subheadline.weight(.semibold))
                        Text(benefit.subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder
    private var errorSection: some View {
        if let errorMessage = authManager.lastErrorMessage, !errorMessage.isEmpty {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(12)
            .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private var actionButtonsSection: some View {
        VStack(spacing: 12) {
            Button {
                Task {
                    await authManager.signIn()
                }
            } label: {
                HStack(spacing: 8) {
                    if isSigningIn {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(isSigningIn ? "Connecting..." : "Sign In")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(isSigningIn)

            Button {
                Task {
                    await authManager.createAccount()
                }
            } label: {
                Text("Create Account")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .disabled(isSigningIn)

            Text("You can always keep listening to your local library without an account.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 4)
        }
    }

    private var backgroundStyle: some ShapeStyle {
        #if os(iOS)
        Color(uiColor: .systemGroupedBackground)
        #else
        Color(nsColor: .windowBackgroundColor)
        #endif
    }
}
#endif
