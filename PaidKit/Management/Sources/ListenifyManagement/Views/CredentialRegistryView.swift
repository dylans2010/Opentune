import AppKit
import SwiftUI

private enum CredentialAction: String, Identifiable {
    case create, rotate, revoke
    var id: String { rawValue }
    var title: String {
        switch self {
        case .create: return "Create Production Credential"
        case .rotate: return "Rotate Production Credential"
        case .revoke: return "Revoke Production Credential"
        }
    }
}

struct CredentialRegistryView: View {
    @Environment(AdminAuthManager.self) private var auth
    @Environment(ManagementModel.self) private var model

    @State private var pendingAction: CredentialAction?
    @State private var reason = ""
    @State private var password = ""
    @State private var notice: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                AdminPageHeader(
                    title: "Credential Registry",
                    subtitle: "Server-only API credentials. Only metadata is shown here; plaintext is never stored or returned again after one-time reveal.",
                    isLoading: model.credentials.isLoading
                ) {
                    Task { await model.credentials.load(client: model.client) }
                }
                if let error = model.credentials.error { AdminNotice(text: error, isError: true) }
                if let notice { AdminNotice(text: notice, isError: false) }

                if !model.isOwner {
                    AdminNotice(text: "Only an owner administrator can view or manage production credential metadata.", isError: true)
                }

                if let secret = model.credentials.oneTimeSecret {
                    AdminCard {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("One-Time Secret — Copy Now", systemImage: "exclamationmark.triangle.fill")
                                .font(.headline)
                                .foregroundStyle(.orange)
                            Text(model.credentials.oneTimeWarning ?? "This secret is shown once. Store it only in the website server secret manager as PRODUCTION_GENERATION_KEY.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            Text(secret)
                                .font(.system(.callout, design: .monospaced))
                                .textSelection(.enabled)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.black.opacity(0.18), in: RoundedRectangle(cornerRadius: 8))
                            HStack {
                                Button {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(secret, forType: .string)
                                    notice = "Secret copied. Paste it into the website server secret manager now."
                                } label: {
                                    Label("Copy Secret", systemImage: "doc.on.doc")
                                }
                                .buttonStyle(.borderedProminent)
                                Button("Hide Secret", role: .destructive) {
                                    model.credentials.clearOneTimeSecret()
                                }
                            }
                        }
                    }
                }

                AdminCard {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(model.credentials.name).font(.headline)
                                Text("Production environment · Scope: fulfillment:generate")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            AdminPill(
                                text: model.credentials.configured ? "ACTIVE" : "NOT CONFIGURED",
                                color: model.credentials.configured ? .green : .orange
                            )
                        }
                        if let active = model.credentials.active {
                            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 8) {
                                GridRow { AdminKeyValue(title: "Key ID", value: active.keyId ?? "—"); AdminKeyValue(title: "Version", value: "\(active.version ?? 0)") }
                                GridRow { AdminKeyValue(title: "Created", value: AdminFormat.date(active.createdAt)); AdminKeyValue(title: "Last Used", value: AdminFormat.date(active.lastUsedAt)) }
                                GridRow { AdminKeyValue(title: "Scopes", value: (active.scopes ?? []).joined(separator: ", ")); AdminKeyValue(title: "Status", value: active.status ?? "—") }
                            }
                        } else {
                            Text("No active production credential exists. Create one only during approved provisioning.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        if model.isOwner {
                            HStack(spacing: 10) {
                                if model.credentials.configured {
                                    Button("Rotate Credential") { begin(.rotate) }
                                    Button("Revoke Credential", role: .destructive) { begin(.revoke) }
                                } else {
                                    Button("Create Credential") { begin(.create) }
                                        .buttonStyle(.borderedProminent)
                                }
                            }
                            .disabled(model.credentials.isLoading)
                        }
                    }
                }

                AdminCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Version History").font(.headline)
                        if model.credentials.history.isEmpty {
                            Text("No credential versions recorded.").font(.callout).foregroundStyle(.secondary)
                        } else {
                            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
                                GridRow {
                                    Text("Version").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Key ID").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Status").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Created").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Revoked").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Reason").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                }
                                Divider()
                                ForEach(model.credentials.history) { item in
                                    GridRow {
                                        Text("v\(item.version ?? 0)").font(.callout.monospaced())
                                        Text(item.keyId ?? "—").font(.caption.monospaced()).textSelection(.enabled)
                                        AdminPill(text: (item.status ?? "—").uppercased(), color: AdminTint.status(item.status))
                                        Text(AdminFormat.date(item.createdAt)).font(.caption)
                                        Text(AdminFormat.date(item.revokedAt)).font(.caption)
                                        Text(item.revokedReason ?? "—").font(.caption)
                                    }
                                    Divider().opacity(0.4)
                                }
                            }
                        }
                    }
                }
            }
        }
        .task { await model.credentials.load(client: model.client) }
        .alert(pendingAction?.title ?? "Confirm Credential Change", isPresented: Binding(
            get: { pendingAction != nil },
            set: { if !$0 { pendingAction = nil; password = "" } }
        )) {
            SecureField("Administrator password", text: $password)
            TextField("Reason", text: $reason)
            Button("Cancel", role: .cancel) { pendingAction = nil; password = "" }
            Button("Confirm", role: .destructive) { Task { await confirm() } }
        } message: {
            Text(confirmationMessage)
        }
    }

    private var confirmationMessage: String {
        switch pendingAction {
        case .create:
            return "Create PRODUCTION_GENERATION_KEY for production with scope fulfillment:generate? Enter your password to confirm owner step-up."
        case .rotate:
            return "Rotate to a new production credential? The previous version stops working at cutover. Replace the website server secret immediately. Enter your password to confirm owner step-up."
        case .revoke:
            return "Revoke the active production credential? Future website generation stops. Existing activation keys and devices stay valid. Enter your password and a required reason."
        case nil:
            return ""
        }
    }

    private func begin(_ action: CredentialAction) {
        reason = action == .create ? "initial_provisioning" : action == .rotate ? "scheduled_rotation" : ""
        password = ""
        notice = nil
        pendingAction = action
    }

    private func confirm() async {
        guard let action = pendingAction else { return }
        if action == .revoke && reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            model.credentials.error = "A reason is required to revoke the production credential."
            return
        }
        let secretPassword = password
        pendingAction = nil
        password = ""
        do {
            let stepUp = try await auth.reauthenticate(password: secretPassword)
            await model.setToken(stepUp)
            switch action {
            case .create:
                await model.credentials.create(reason: reason, stepUpToken: stepUp, client: model.client)
                notice = "Production credential created."
            case .rotate:
                await model.credentials.rotate(reason: reason, stepUpToken: stepUp, client: model.client)
                notice = "Production credential rotated. Replace the website server secret immediately."
            case .revoke:
                await model.credentials.revoke(reason: reason, stepUpToken: stepUp, client: model.client)
                notice = "Production credential revoked."
            }
        } catch {
            model.credentials.error = error.localizedDescription
        }
    }
}
