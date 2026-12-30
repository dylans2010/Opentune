import Foundation
import Observation
import SwiftUI

enum PKManagementSection: String, CaseIterable, Identifiable, Sendable {
    case deviceLimits
    case featureFlags
    case credentials
    case idempotency
    case devices
    case fulfillments
    case replacementChallenges
    case securityEvents
    case restrictions
    case playbackSessions
    case jobs
    case atomicRPCs

    var id: String { rawValue }

    var title: String {
        switch self {
        case .deviceLimits: return "Device Limits"
        case .featureFlags: return "Feature Flags"
        case .credentials: return "Credential Registry"
        case .idempotency: return "Idempotency"
        case .devices: return "Device Registry"
        case .fulfillments: return "Fulfillments"
        case .replacementChallenges: return "Replacement Challenges"
        case .securityEvents: return "Security Events"
        case .restrictions: return "Restrictions"
        case .playbackSessions: return "Playback Sessions"
        case .jobs: return "Jobs"
        case .atomicRPCs: return "Atomic RPCs"
        }
    }

    var systemImage: String {
        switch self {
        case .deviceLimits: return "laptopcomputer.and.iphone"
        case .featureFlags: return "flag.fill"
        case .credentials: return "key.horizontal.fill"
        case .idempotency: return "arrow.triangle.2.circlepath"
        case .devices: return "desktopcomputer"
        case .fulfillments: return "shippingbox.fill"
        case .replacementChallenges: return "arrow.triangle.swap"
        case .securityEvents: return "exclamationmark.shield.fill"
        case .restrictions: return "person.crop.circle.badge.xmark"
        case .playbackSessions: return "play.circle.fill"
        case .jobs: return "list.bullet.rectangle.portrait.fill"
        case .atomicRPCs: return "atom"
        }
    }

    var subtitle: String {
        switch self {
        case .deviceLimits: return "Plan device caps and active binding counts."
        case .featureFlags: return "Edit global_feature_flags (FeatureFlags.plist) for every app."
        case .credentials: return "Production generation credential metadata and step-up actions."
        case .idempotency: return "Durable mutating-request records."
        case .devices: return "Registrations, proof challenges and device bindings."
        case .fulfillments: return "Verified fulfillment records and safe retry or reconcile."
        case .replacementChallenges: return "Short-lived bound replacement confirmation records."
        case .securityEvents: return "Sanitized events and review state."
        case .restrictions: return "Account restrictions and restore actions."
        case .playbackSessions: return "Active and released playback leases."
        case .jobs: return "Batch job status and sanitized results."
        case .atomicRPCs: return "Gated atomic database operations."
        }
    }
}

/// Bottom-of-Your Plan entry list. Every protection view is listed directly
/// here and opens in a sheet with its own admin sign-in session.
struct PKManagementPlanSection: View {
    @State private var auth = AdminAuthManager()
    @State private var selected: PKManagementSection?

    var body: some View {
        Section {
            ForEach(PKManagementSection.allCases) { section in
                Button {
                    Haptics.selection()
                    selected = section
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: section.systemImage)
                            .foregroundStyle(AppTheme.accent)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(section.title)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(AppTheme.primaryText)
                            Text(section.subtitle)
                                .font(.caption)
                                .foregroundStyle(AppTheme.subtle)
                        }
                        Spacer(minLength: 6)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.subtle)
                    }
                }
                .accessibilityIdentifier("pk-management-\(section.rawValue)")
            }
        } header: {
            Text("Protection Management")
        } footer: {
            Text("Administrative tools for device protection, credentials, fulfillments, security and jobs. Sign in with a Supabase administrator account. The session is kept in Keychain.")
        }
        .sheet(item: $selected) { section in
            PKManagementConsoleView(section: section)
                .environment(auth)
        }
    }
}

@MainActor
@Observable
final class PKManagementModel {
    let client = AdminAPIClient()
    let deviceLimits = DeviceLimitsManager()
    let featureFlags = FeatureFlagsManager()
    let credentials = CredentialRegistryManager()
    let idempotency = IdempotencyManager()
    let devices = DeviceRegistryManager()
    let fulfillments = FulfillmentsManager()
    let replacementChallenges = ReplacementChallengesManager()
    let securityEvents = SecurityEventsManager()
    let restrictions = RestrictionsManager()
    let playbackSessions = PlaybackSessionsManager()
    let jobs = JobsManager()
    let atomicRPCs = AtomicRPCManager()
    private(set) var actorRole: String?
    var roleError: String?

    var canSupport: Bool { actorRole.map { ["support", "admin", "owner"].contains($0) } ?? false }
    var canAdmin: Bool { actorRole.map { ["admin", "owner"].contains($0) } ?? false }
    var isOwner: Bool { actorRole == "owner" }

    func setToken(_ token: String?) async {
        await client.setAccessToken(token)
        if token == nil { actorRole = nil }
    }

    func loadRole() async {
        roleError = nil
        do {
            let response: AdminOverviewResponse = try await client.get("/admin/overview")
            actorRole = response.actorRole
        } catch {
            roleError = error.localizedDescription
        }
    }
}

struct PKManagementConsoleView: View {
    @Environment(AdminAuthManager.self) private var auth
    @Environment(\.dismiss) private var dismiss
    let section: PKManagementSection
    @State private var model = PKManagementModel()

    var body: some View {
        NavigationStack {
            Group {
                if auth.isAuthenticated {
                    detail
                        .environment(model)
                } else {
                    PKManagementLoginView()
                }
            }
            .navigationTitle(section.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                if auth.isAuthenticated {
                    ToolbarItem(placement: .primaryAction) {
                        Menu {
                            if let email = auth.session?.user.email {
                                Text(email)
                            }
                            if let role = model.actorRole {
                                Text("Role: \(role.capitalized)")
                            }
                            Button(role: .destructive) {
                                auth.signOut()
                                Task { await model.setToken(nil) }
                            } label: {
                                Label("Sign Out", systemImage: "rectangle.portrait.and.arrow.right")
                            }
                        } label: {
                            Image(systemName: "person.crop.circle")
                        }
                    }
                }
            }
            .task(id: auth.session?.accessToken) {
                await model.setToken(auth.session?.accessToken)
                guard auth.isAuthenticated else { return }
                await model.loadRole()
            }
            .task { await auth.restoreIfNeeded() }
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch section {
        case .deviceLimits: PKDeviceLimitsView()
        case .featureFlags: PKFeatureFlagsView()
        case .credentials: PKCredentialRegistryView()
        case .idempotency: PKIdempotencyView()
        case .devices: PKDeviceRegistryView()
        case .fulfillments: PKFulfillmentsView()
        case .replacementChallenges: PKReplacementChallengesView()
        case .securityEvents: PKSecurityEventsView()
        case .restrictions: PKRestrictionsView()
        case .playbackSessions: PKPlaybackSessionsView()
        case .jobs: PKJobsView()
        case .atomicRPCs: PKAtomicRPCsView()
        }
    }
}

private struct PKManagementLoginView: View {
    @Environment(AdminAuthManager.self) private var auth
    @State private var email = ""
    @State private var password = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Image(systemName: "lock.shield.fill")
                        .font(.largeTitle)
                        .foregroundStyle(AppTheme.accent)
                    Text("Administrator Sign In")
                        .font(.title3.bold())
                    Text("Use a Supabase administrator account with a row in pk_admin_roles.")
                        .font(.footnote)
                        .foregroundStyle(AppTheme.subtle)
                }
                PKAdminCard {
                    VStack(spacing: 12) {
                        TextField("Administrator email", text: $email)
                            .textContentType(.username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.emailAddress)
                            .padding(12)
                            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10))
                        SecureField("Password", text: $password)
                            .textContentType(.password)
                            .padding(12)
                            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10))
                            .onSubmit { submit() }
                        if let error = auth.error, !error.isEmpty {
                            PKAdminBanner(text: error, isError: true)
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
                            .padding(.vertical, 10)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(auth.isBusy || email.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty)
                    }
                }
                Text("Only the administrator session is stored in Keychain. No service-role key or generation secret is stored in the app.")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
            }
            .padding(20)
        }
        .background(Color(.systemGroupedBackground))
    }

    private func submit() {
        Task { await auth.signIn(email: email, password: password) }
    }
}

// MARK: - Shared iOS management UI

struct PKAdminBanner: View {
    let text: String
    let isError: Bool

    var body: some View {
        Label(text, systemImage: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
            .font(.footnote)
            .foregroundStyle(isError ? .orange : .green)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background((isError ? Color.orange : Color.green).opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct PKAdminCard<Content: View>: View {
    private let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

struct PKAdminPill: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .foregroundStyle(color)
            .background(color.opacity(0.14), in: Capsule())
    }
}

struct PKAdminValueRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title)
                .font(.footnote)
                .foregroundStyle(AppTheme.subtle)
            Spacer(minLength: 8)
            Text(value.isEmpty ? "—" : value)
                .font(.footnote.weight(.medium))
                .foregroundStyle(AppTheme.primaryText)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }
}

struct PKAdminHeaderCard: View {
    let title: String
    let subtitle: String
    let isLoading: Bool
    let refresh: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(subtitle).font(.caption).foregroundStyle(AppTheme.subtle)
            }
            Spacer()
            Button {
                refresh()
            } label: {
                if isLoading { ProgressView().controlSize(.small) }
                else { Image(systemName: "arrow.clockwise") }
            }
            .buttonStyle(.bordered)
            .disabled(isLoading)
            .accessibilityLabel("Refresh")
        }
    }
}

enum PKAdminTint {
    static func status(_ status: String?) -> Color {
        switch (status ?? "").lowercased() {
        case "active", "issued", "verified", "completed", "enabled", "reviewed": return .green
        case "pending", "running", "in_progress", "eligible", "open": return .orange
        case "failed", "revoked", "rejected", "expired", "restricted", "critical": return .red
        case "removed", "released", "restored", "dismissed", "superseded", "disabled": return .secondary
        default: return .accentColor
        }
    }

    static func severity(_ severity: String?) -> Color {
        switch (severity ?? "").lowercased() {
        case "critical", "high": return .red
        case "medium": return .orange
        case "low": return .yellow
        default: return .secondary
        }
    }

    static func plan(_ plan: AdminPlan) -> Color {
        switch plan.id {
        case "plus": return .blue
        case "pro": return .purple
        case "premium": return .pink
        case "unlimited": return .orange
        case "one": return .red
        default: return .secondary
        }
    }
}

extension View {
    func pkManagementCanvas() -> some View {
        self
            .background(Color(.systemGroupedBackground))
    }
}
