import SwiftUI

struct LoginView: View {
    @Environment(AdminAuthManager.self) private var auth
    @State private var email = ""
    @State private var password = ""
    @State private var showConfiguration = false
    @AppStorage("admin.supabase.url") private var customURL = ""
    @AppStorage("admin.supabase.anonKey") private var customAnonKey = ""

    var body: some View {
        VStack(spacing: 22) {
            Spacer()
            Image(systemName: "key.horizontal.fill")
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(Color.accentColor)
            VStack(spacing: 6) {
                Text("Listenify Management")
                    .font(.largeTitle.weight(.bold))
                Text("Private administration for PaidKit plans, keys, devices and protection.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            VStack(alignment: .leading, spacing: 12) {
                TextField("Administrator email", text: $email)
                    .textContentType(.username)
                SecureField("Password", text: $password)
                    .textContentType(.password)
                    .onSubmit { submit() }
                if let error = auth.error, !error.isEmpty {
                    AdminNotice(text: error, isError: true)
                }
                Button {
                    submit()
                } label: {
                    HStack(spacing: 8) {
                        if auth.isBusy { ProgressView().controlSize(.small) }
                        Text(auth.isBusy ? "Signing in…" : "Sign In")
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .disabled(auth.isBusy || email.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty)
            }
            .padding(20)
            .frame(maxWidth: 420)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))

            Button("Connection settings") { showConfiguration.toggle() }
                .buttonStyle(.link)
            if showConfiguration {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Optional. Use only a publishable (anon) key. Never store a service-role or generation secret here.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("Supabase URL", text: $customURL)
                    SecureField("Publishable key", text: $customAnonKey)
                }
                .frame(maxWidth: 420)
            }
            Spacer()
            Text("The session is stored in the system Keychain. No service-role key is present in this app.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func submit() {
        Task { await auth.signIn(email: email, password: password) }
    }
}
