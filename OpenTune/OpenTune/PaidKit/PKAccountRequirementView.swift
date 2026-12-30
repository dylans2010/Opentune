import OpenAuthKit
import SwiftUI

/// Native account requirement screen shown before an unauthenticated user
/// tries to activate a plan. Sign-in uses the existing Auth0 flow.
struct PKAccountRequirementView: View {
    @EnvironmentObject private var authManager: OpenAuthManager
    var onCancel: (() -> Void)?

    private var isSigningIn: Bool {
        authManager.state == .signingIn
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                ZStack {
                    Circle()
                        .fill(AppTheme.accent.opacity(0.14))
                        .frame(width: 84, height: 84)
                    Image(systemName: "person.crop.circle.badge.checkmark")
                        .font(.system(size: 40, weight: .semibold))
                        .foregroundStyle(AppTheme.accent)
                }
                .padding(.top, 16)

                VStack(spacing: 8) {
                    Text("A Listenify Account Is Required")
                        .font(.title3.bold())
                        .multilineTextAlignment(.center)
                    Text("Plans belong to your Listenify account, not to this device. Sign in or create an account to activate an activation key and keep your membership on every device you use.")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.subtle)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: 400)

                if let message = authManager.lastErrorMessage, !message.isEmpty {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                        Text(message)
                            .font(.footnote)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(12)
                    .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                VStack(spacing: 12) {
                    Button {
                        Haptics.selection()
                        Task { await authManager.signIn() }
                    } label: {
                        HStack(spacing: 8) {
                            if isSigningIn { ProgressView().controlSize(.small) }
                            Text(isSigningIn ? "Connecting…" : "Sign In")
                                .fontWeight(.semibold)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(isSigningIn)
                    .accessibilityIdentifier("pk-account-sign-in")

                    Button {
                        Haptics.selection()
                        Task { await authManager.createAccount() }
                    } label: {
                        Text("Create Account")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .disabled(isSigningIn)
                    .accessibilityIdentifier("pk-account-create")

                    Button("Cancel", role: .cancel) {
                        onCancel?()
                    }
                    .disabled(isSigningIn)
                    .padding(.top, 4)
                    .accessibilityIdentifier("pk-account-cancel")
                }
                .frame(maxWidth: 400)
            }
            .padding(24)
            .frame(maxWidth: .infinity)
        }
    }
}
