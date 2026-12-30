import SwiftUI
import UIKit

// MARK: - Device Limits

struct PKDeviceLimitsView: View {
    @Environment(PKManagementModel.self) private var model

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                PKAdminHeaderCard(
                    title: "Device Limits",
                    subtitle: "Effective plan policy from pk_plans.max_devices and device_policy metadata.",
                    isLoading: model.deviceLimits.isLoading
                ) { Task { await model.deviceLimits.load(client: model.client) } }
                if let error = model.deviceLimits.error { PKAdminBanner(text: error, isError: true) }
                ForEach(model.deviceLimits.plans) { plan in
                    PKAdminCard {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(plan.name).font(.headline)
                                    Text(plan.id).font(.caption.monospaced()).foregroundStyle(AppTheme.subtle)
                                }
                                Spacer()
                                PKAdminPill(text: plan.isEnabled == true ? "ENABLED" : "DISABLED", color: plan.isEnabled == true ? .green : .secondary)
                            }
                            HStack(spacing: 8) {
                                Image(systemName: "laptopcomputer.and.iphone").foregroundStyle(PKAdminTint.plan(plan))
                                Text(plan.limitText).font(.title3.weight(.semibold))
                            }
                            if let policy = plan.devicePolicy {
                                Text(policy.requiresKeyRedemption == true ? "Requires activation key" : "No paid key required")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.subtle)
                            }
                            Divider()
                            PKAdminValueRow(title: "Active bindings", value: "\(plan.activeBindings ?? 0)")
                            PKAdminValueRow(title: "Max devices", value: "\(plan.maxDevices ?? 0)")
                        }
                    }
                }
                if !model.deviceLimits.config.isEmpty {
                    PKAdminCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Related Policy").font(.headline)
                            ForEach(model.deviceLimits.config) { item in
                                PKAdminValueRow(title: item.key, value: item.value.displayText)
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
        .pkManagementCanvas()
        .task { await model.deviceLimits.load(client: model.client) }
    }
}

// MARK: - Credential Registry

private enum PKCredentialAction: String, Identifiable {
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

struct PKCredentialRegistryView: View {
    @Environment(AdminAuthManager.self) private var auth
    @Environment(PKManagementModel.self) private var model
    @State private var pending: PKCredentialAction?
    @State private var reason = ""
    @State private var password = ""
    @State private var notice: String?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                PKAdminHeaderCard(
                    title: "Credential Registry",
                    subtitle: "Production credential metadata. Plaintext is shown once and never stored.",
                    isLoading: model.credentials.isLoading
                ) { Task { await model.credentials.load(client: model.client) } }
                if let error = model.credentials.error { PKAdminBanner(text: error, isError: true) }
                if let notice { PKAdminBanner(text: notice, isError: false) }
                if !model.isOwner {
                    PKAdminBanner(text: "Only an owner administrator can view or manage production credential metadata.", isError: true)
                }
                if let secret = model.credentials.oneTimeSecret {
                    PKAdminCard {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("One-Time Secret — Copy Now", systemImage: "exclamationmark.triangle.fill")
                                .font(.headline)
                                .foregroundStyle(.orange)
                            Text(model.credentials.oneTimeWarning ?? "Store this secret only in the website server secret manager as PRODUCTION_GENERATION_KEY.")
                                .font(.footnote)
                                .foregroundStyle(AppTheme.subtle)
                            Text(secret)
                                .font(.system(.footnote, design: .monospaced))
                                .textSelection(.enabled)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
                            HStack {
                                Button {
                                    UIPasteboard.general.string = secret
                                    notice = "Secret copied. Paste it into the website server secret manager now."
                                } label: {
                                    Label("Copy Secret", systemImage: "doc.on.doc")
                                }
                                .buttonStyle(.borderedProminent)
                                Button("Hide Secret", role: .destructive) {
                                    model.credentials.clearOneTimeSecret()
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                    }
                }
                PKAdminCard {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(model.credentials.name).font(.headline)
                            Spacer()
                            PKAdminPill(text: model.credentials.configured ? "ACTIVE" : "NOT CONFIGURED", color: model.credentials.configured ? .green : .orange)
                        }
                        if let active = model.credentials.active {
                            PKAdminValueRow(title: "Key ID", value: active.keyId ?? "—")
                            PKAdminValueRow(title: "Version", value: "\(active.version ?? 0)")
                            PKAdminValueRow(title: "Scopes", value: (active.scopes ?? []).joined(separator: ", "))
                            PKAdminValueRow(title: "Created", value: AdminFormat.date(active.createdAt))
                            PKAdminValueRow(title: "Last Used", value: AdminFormat.date(active.lastUsedAt))
                        } else {
                            Text("No active production credential exists. Create one only during approved provisioning.")
                                .font(.footnote)
                                .foregroundStyle(AppTheme.subtle)
                        }
                        if model.isOwner {
                            HStack(spacing: 10) {
                                if model.credentials.configured {
                                    Button("Rotate") { begin(.rotate) }.buttonStyle(.bordered)
                                    Button("Revoke", role: .destructive) { begin(.revoke) }.buttonStyle(.bordered)
                                } else {
                                    Button("Create Credential") { begin(.create) }
                                        .buttonStyle(.borderedProminent)
                                }
                            }
                        }
                    }
                }
                PKAdminCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Version History").font(.headline)
                        if model.credentials.history.isEmpty {
                            Text("No credential versions recorded.").font(.footnote).foregroundStyle(AppTheme.subtle)
                        } else {
                            ForEach(model.credentials.history) { item in
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text("v\(item.version ?? 0)").font(.subheadline.monospaced().weight(.semibold))
                                        Spacer()
                                        PKAdminPill(text: (item.status ?? "—").uppercased(), color: PKAdminTint.status(item.status))
                                    }
                                    Text(item.keyId ?? "—").font(.caption.monospaced()).foregroundStyle(AppTheme.subtle)
                                    PKAdminValueRow(title: "Created", value: AdminFormat.date(item.createdAt))
                                    PKAdminValueRow(title: "Revoked", value: AdminFormat.date(item.revokedAt))
                                    PKAdminValueRow(title: "Reason", value: item.revokedReason ?? "—")
                                }
                                .padding(.vertical, 6)
                                Divider()
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
        .pkManagementCanvas()
        .task { await model.credentials.load(client: model.client) }
        .alert(pending?.title ?? "Confirm Change", isPresented: Binding(
            get: { pending != nil },
            set: { if !$0 { pending = nil; password = "" } }
        )) {
            SecureField("Administrator password", text: $password)
            TextField("Reason", text: $reason)
            Button("Cancel", role: .cancel) { pending = nil; password = "" }
            Button("Confirm", role: .destructive) { Task { await confirm() } }
        } message: {
            switch pending {
            case .create:
                return Text("Create PRODUCTION_GENERATION_KEY for production with scope fulfillment:generate? Enter your password for owner step-up.")
            case .rotate:
                return Text("Rotate to a new production credential? The old version stops working at cutover. Replace the website server secret immediately.")
            case .revoke:
                return Text("Revoke the active production credential? Future website generation stops. Existing keys and devices stay valid. Enter a required reason.")
            case nil:
                return Text("")
            }
        }
    }

    private func begin(_ action: PKCredentialAction) {
        reason = action == .create ? "initial_provisioning" : action == .rotate ? "scheduled_rotation" : ""
        password = ""
        notice = nil
        pending = action
    }

    private func confirm() async {
        guard let action = pending else { return }
        if action == .revoke && reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            model.credentials.error = "A reason is required to revoke the production credential."
            return
        }
        let typedPassword = password
        pending = nil
        password = ""
        do {
            let stepUp = try await auth.reauthenticate(password: typedPassword)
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

// MARK: - Idempotency

struct PKIdempotencyView: View {
    @Environment(PKManagementModel.self) private var model
    @State private var scope = ""
    @State private var status = ""

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                PKAdminHeaderCard(
                    title: "Idempotency",
                    subtitle: "Durable mutating-request records. Response bodies stay private.",
                    isLoading: model.idempotency.isLoading
                ) { Task { await load() } }
                if let error = model.idempotency.error { PKAdminBanner(text: error, isError: true) }
                PKAdminCard {
                    VStack(spacing: 10) {
                        TextField("Scope filter", text: $scope)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(10)
                            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
                        Picker("Status", selection: $status) {
                            Text("All").tag("")
                            Text("In progress").tag("in_progress")
                            Text("Completed").tag("completed")
                        }
                        .pickerStyle(.segmented)
                        Button("Apply Filters") { Task { await load() } }
                            .buttonStyle(.bordered)
                    }
                }
                PKAdminCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("\(model.idempotency.total) Records").font(.headline)
                        if model.idempotency.records.isEmpty {
                            Text("No idempotency records match these filters.").font(.footnote).foregroundStyle(AppTheme.subtle)
                        }
                        ForEach(model.idempotency.records) { record in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(record.scope).font(.caption.monospaced().weight(.semibold))
                                    Spacer()
                                    PKAdminPill(text: (record.status ?? "—").uppercased(), color: PKAdminTint.status(record.status))
                                }
                                PKAdminValueRow(title: "Actor", value: AdminFormat.short(record.actorKey, limit: 24))
                                PKAdminValueRow(title: "Key", value: AdminFormat.short(record.idempotencyKey, limit: 24))
                                PKAdminValueRow(title: "HTTP", value: record.statusCode.map(String.init) ?? "—")
                                PKAdminValueRow(title: "Created", value: AdminFormat.date(record.createdAt))
                                PKAdminValueRow(title: "Expires", value: AdminFormat.date(record.expiresAt))
                            }
                            .padding(.vertical, 6)
                            Divider()
                        }
                    }
                }
            }
            .padding(16)
        }
        .pkManagementCanvas()
        .task { await load() }
    }

    private func load() async {
        await model.idempotency.load(client: model.client, scope: scope, status: status)
    }
}

// MARK: - Device Registry

private enum PKDeviceTab: String, CaseIterable, Identifiable {
    case registrations = "Registrations"
    case challenges = "Proof Challenges"
    case bindings = "Bindings"
    var id: String { rawValue }
}

struct PKDeviceRegistryView: View {
    @Environment(PKManagementModel.self) private var model
    @State private var tab: PKDeviceTab = .registrations
    @State private var accountId = ""
    @State private var status = ""
    @State private var notice: String?
    @State private var pendingRemoval: DeviceBinding?
    @State private var reason = "removed_by_admin"

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                PKAdminHeaderCard(
                    title: "Device Registry",
                    subtitle: "Registrations, proof challenges and bindings. Nonces are never shown.",
                    isLoading: model.devices.isLoading
                ) { Task { await load() } }
                if let error = model.devices.error { PKAdminBanner(text: error, isError: true) }
                if let notice { PKAdminBanner(text: notice, isError: false) }
                PKAdminCard {
                    VStack(spacing: 10) {
                        Picker("View", selection: $tab) {
                            ForEach(PKDeviceTab.allCases) { item in Text(item.rawValue).tag(item) }
                        }
                        .pickerStyle(.segmented)
                        TextField("Account filter", text: $accountId)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(10)
                            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
                        Picker("Status", selection: $status) {
                            Text("All").tag("")
                            Text("Active").tag("active")
                            Text("Revoked").tag("revoked")
                            Text("Removed").tag("removed")
                            Text("Replaced").tag("replaced")
                        }
                        Button("Apply Filters") { Task { await load() } }
                            .buttonStyle(.bordered)
                    }
                }
                switch tab {
                case .registrations: registrations
                case .challenges: challenges
                case .bindings: bindings
                }
            }
            .padding(16)
        }
        .pkManagementCanvas()
        .task { await load() }
        .alert("Remove Device Binding?", isPresented: Binding(
            get: { pendingRemoval != nil },
            set: { if !$0 { pendingRemoval = nil } }
        )) {
            TextField("Reason", text: $reason)
            Button("Cancel", role: .cancel) { pendingRemoval = nil }
            Button("Remove", role: .destructive) { Task { await removePending() } }
        } message: {
            Text("This frees one device slot and revokes active playback leases for this device.")
        }
    }

    @ViewBuilder
    private var registrations: some View {
        PKAdminCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("\(model.devices.registrationsTotal) Registrations").font(.headline)
                if model.devices.registrations.isEmpty {
                    Text("No registered devices match these filters.").font(.footnote).foregroundStyle(AppTheme.subtle)
                }
                ForEach(model.devices.registrations) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(item.deviceName ?? "Unnamed device").font(.subheadline.weight(.semibold))
                            Spacer()
                            PKAdminPill(text: (item.status ?? "—").uppercased(), color: PKAdminTint.status(item.status))
                        }
                        PKAdminValueRow(title: "Device", value: item.deviceId)
                        PKAdminValueRow(title: "Account", value: item.accountId ?? "—")
                        PKAdminValueRow(title: "Platform", value: item.platform ?? "—")
                        PKAdminValueRow(title: "Registered", value: AdminFormat.date(item.registeredAt))
                        PKAdminValueRow(title: "Last Seen", value: AdminFormat.date(item.lastSeenAt))
                        PKAdminValueRow(title: "Public Key", value: AdminFormat.short(item.installationPublicKey, limit: 28))
                    }
                    .padding(.vertical, 6)
                    Divider()
                }
            }
        }
    }

    @ViewBuilder
    private var challenges: some View {
        PKAdminCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("\(model.devices.challengesTotal) Proof Challenges").font(.headline)
                if model.devices.challenges.isEmpty {
                    Text("No device proof challenges match these filters.").font(.footnote).foregroundStyle(AppTheme.subtle)
                }
                ForEach(model.devices.challenges) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(item.purpose ?? "—").font(.subheadline.weight(.semibold))
                            Spacer()
                            PKAdminPill(text: item.consumedAt == nil ? "UNCONSUMED" : "CONSUMED", color: item.consumedAt == nil ? .orange : .secondary)
                        }
                        PKAdminValueRow(title: "Challenge", value: item.id)
                        PKAdminValueRow(title: "Account", value: item.accountId ?? "—")
                        PKAdminValueRow(title: "Device", value: item.deviceId ?? "—")
                        PKAdminValueRow(title: "Created", value: AdminFormat.date(item.createdAt))
                        PKAdminValueRow(title: "Expires", value: AdminFormat.date(item.expiresAt))
                    }
                    .padding(.vertical, 6)
                    Divider()
                }
            }
        }
    }

    @ViewBuilder
    private var bindings: some View {
        PKAdminCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("\(model.devices.bindingsTotal) Bindings").font(.headline)
                if model.devices.bindings.isEmpty {
                    Text("No device bindings match these filters.").font(.footnote).foregroundStyle(AppTheme.subtle)
                }
                ForEach(model.devices.bindings) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(item.deviceName ?? "Unnamed device").font(.subheadline.weight(.semibold))
                            Spacer()
                            PKAdminPill(text: (item.status ?? "—").uppercased(), color: PKAdminTint.status(item.status))
                        }
                        PKAdminValueRow(title: "Binding", value: item.id)
                        PKAdminValueRow(title: "Account", value: item.accountId ?? "—")
                        PKAdminValueRow(title: "Device", value: item.deviceId ?? "—")
                        PKAdminValueRow(title: "Platform", value: item.platform ?? "—")
                        PKAdminValueRow(title: "Activated", value: AdminFormat.date(item.activatedAt))
                        PKAdminValueRow(title: "Removed", value: item.removedAt == nil ? (item.removalReason ?? "—") : AdminFormat.date(item.removedAt))
                        if item.status == "active" && model.canSupport {
                            Button("Remove Device", role: .destructive) {
                                reason = "removed_by_admin"
                                pendingRemoval = item
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding(.vertical, 6)
                    Divider()
                }
            }
        }
    }

    private func load() async {
        await model.devices.load(client: model.client, accountId: accountId, status: status)
    }

    private func removePending() async {
        guard let binding = pendingRemoval else { return }
        pendingRemoval = nil
        notice = await model.devices.removeBinding(binding, reason: reason, client: model.client)
    }
}

// MARK: - Fulfillments

private enum PKFulfillmentActionKind: String {
    case reconcile, retry
    var title: String { self == .reconcile ? "Reconcile Fulfillment?" : "Retry Fulfillment?" }
}

private struct PKPendingFulfillmentAction: Identifiable {
    let id = UUID()
    let kind: PKFulfillmentActionKind
    let fulfillment: Fulfillment
}

struct PKFulfillmentsView: View {
    @Environment(PKManagementModel.self) private var model
    @State private var accountId = ""
    @State private var status = ""
    @State private var notice: String?
    @State private var pending: PKPendingFulfillmentAction?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                PKAdminHeaderCard(
                    title: "Fulfillments",
                    subtitle: "Verified fulfillment records and safe retry or reconcile actions.",
                    isLoading: model.fulfillments.isLoading
                ) { Task { await load() } }
                if let error = model.fulfillments.error { PKAdminBanner(text: error, isError: true) }
                if let notice { PKAdminBanner(text: notice, isError: false) }
                if let key = model.fulfillments.oneTimeKey {
                    PKAdminCard {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("New Activation Key — Copy Now", systemImage: "key.fill")
                                .font(.headline)
                                .foregroundStyle(.orange)
                            Text(model.fulfillments.oneTimeWarning ?? "The full key is shown once and is never stored.")
                                .font(.footnote)
                                .foregroundStyle(AppTheme.subtle)
                            Text(key.key ?? "—")
                                .font(.system(.footnote, design: .monospaced))
                                .textSelection(.enabled)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
                            HStack {
                                Button {
                                    UIPasteboard.general.string = key.key ?? ""
                                    notice = "Activation key copied."
                                } label: {
                                    Label("Copy Key", systemImage: "doc.on.doc")
                                }
                                .buttonStyle(.borderedProminent)
                                Button("Hide Key", role: .destructive) {
                                    model.fulfillments.clearOneTimeKey()
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                    }
                }
                PKAdminCard {
                    VStack(spacing: 10) {
                        TextField("Account filter", text: $accountId)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(10)
                            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
                        Picker("Status", selection: $status) {
                            Text("All").tag("")
                            Text("Eligible").tag("eligible")
                            Text("Issued").tag("issued")
                            Text("Superseded").tag("superseded")
                            Text("Revoked").tag("revoked")
                            Text("Failed").tag("failed")
                        }
                        Button("Apply Filters") { Task { await load() } }
                            .buttonStyle(.bordered)
                    }
                }
                PKAdminCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("\(model.fulfillments.total) Records").font(.headline)
                        if model.fulfillments.fulfillments.isEmpty {
                            Text("No fulfillment records match these filters.").font(.footnote).foregroundStyle(AppTheme.subtle)
                        }
                        ForEach(model.fulfillments.fulfillments) { item in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(item.planId ?? "—").font(.subheadline.weight(.semibold))
                                    Spacer()
                                    PKAdminPill(text: (item.status ?? "—").uppercased(), color: PKAdminTint.status(item.status))
                                }
                                PKAdminValueRow(title: "Account", value: item.accountId ?? "—")
                                PKAdminValueRow(title: "Source", value: "\(item.source ?? "—") · \(item.sourceRef ?? "—")")
                                PKAdminValueRow(title: "Issued", value: AdminFormat.date(item.issuedAt))
                                HStack(spacing: 8) {
                                    Button("Inspect") { Task { await model.fulfillments.loadDetail(id: item.id, client: model.client) } }
                                        .buttonStyle(.bordered)
                                    if model.canAdmin {
                                        Button("Reconcile") { pending = PKPendingFulfillmentAction(kind: .reconcile, fulfillment: item) }
                                            .buttonStyle(.bordered)
                                        if item.status != "issued" {
                                            Button("Retry") { pending = PKPendingFulfillmentAction(kind: .retry, fulfillment: item) }
                                                .buttonStyle(.bordered)
                                        }
                                    }
                                }
                            }
                            .padding(.vertical, 6)
                            Divider()
                        }
                    }
                }
                if let detail = model.fulfillments.detail {
                    PKAdminCard {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("Fulfillment Detail").font(.headline)
                                Spacer()
                                PKAdminPill(text: (detail.status ?? "—").uppercased(), color: PKAdminTint.status(detail.status))
                            }
                            PKAdminValueRow(title: "ID", value: detail.id)
                            PKAdminValueRow(title: "Account", value: detail.accountId ?? "—")
                            PKAdminValueRow(title: "Source Ref", value: detail.sourceRef ?? "—")
                            PKAdminValueRow(title: "License Key", value: detail.licenseKeyId ?? "—")
                            PKAdminValueRow(title: "Last Error", value: detail.lastErrorCode ?? "—")
                            if !model.fulfillments.detailBindings.isEmpty {
                                Divider()
                                Text("Linked Devices").font(.subheadline.weight(.semibold))
                                ForEach(model.fulfillments.detailBindings) { binding in
                                    PKAdminValueRow(title: binding.deviceName ?? "Device", value: "\(binding.status ?? "—") · \(AdminFormat.short(binding.deviceId))")
                                }
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
        .pkManagementCanvas()
        .task { await load() }
        .alert(pending?.kind.title ?? "Confirm", isPresented: Binding(
            get: { pending != nil },
            set: { if !$0 { pending = nil } }
        )) {
            Button("Cancel", role: .cancel) { pending = nil }
            Button("Confirm") { Task { await performPending() } }
        } message: {
            Text(pending?.kind == .reconcile
                 ? "Re-verify the linked Patreon membership and repair approved fulfillment state for this account?"
                 : "Retry safe key issuance for this fulfillment? An issued key is never shown again.")
        }
    }

    private func load() async {
        await model.fulfillments.load(client: model.client, accountId: accountId, status: status)
    }

    private func performPending() async {
        guard let action = pending else { return }
        pending = nil
        if action.kind == .reconcile {
            notice = await model.fulfillments.reconcile(id: action.fulfillment.id, client: model.client)
        } else {
            notice = await model.fulfillments.retry(id: action.fulfillment.id, client: model.client)
        }
        await load()
    }
}

// MARK: - Replacement Challenges

struct PKReplacementChallengesView: View {
    @Environment(PKManagementModel.self) private var model
    @State private var accountId = ""

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                PKAdminHeaderCard(
                    title: "Replacement Challenges",
                    subtitle: "Short-lived, account- and device-bound confirmation records. Hashes are never shown.",
                    isLoading: model.replacementChallenges.isLoading
                ) { Task { await load() } }
                if let error = model.replacementChallenges.error { PKAdminBanner(text: error, isError: true) }
                PKAdminCard {
                    HStack(spacing: 8) {
                        TextField("Account filter", text: $accountId)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(10)
                            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
                        Button("Apply") { Task { await load() } }
                            .buttonStyle(.bordered)
                    }
                }
                PKAdminCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("\(model.replacementChallenges.total) Challenges").font(.headline)
                        if model.replacementChallenges.challenges.isEmpty {
                            Text("No replacement challenges match this filter.").font(.footnote).foregroundStyle(AppTheme.subtle)
                        }
                        ForEach(model.replacementChallenges.challenges) { item in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(AdminFormat.short(item.id, limit: 18)).font(.subheadline.monospaced())
                                    Spacer()
                                    PKAdminPill(text: item.consumedAt == nil ? "UNCONSUMED" : "CONSUMED", color: item.consumedAt == nil ? .orange : .secondary)
                                }
                                PKAdminValueRow(title: "Account", value: item.accountId ?? "—")
                                PKAdminValueRow(title: "Device", value: item.deviceId ?? "—")
                                PKAdminValueRow(title: "Old Key", value: item.oldKeyId ?? "—")
                                PKAdminValueRow(title: "Old Entitlement", value: item.oldEntitlementId ?? "—")
                                PKAdminValueRow(title: "Old Version", value: "\(item.oldVersion ?? 0)")
                                PKAdminValueRow(title: "Created", value: AdminFormat.date(item.createdAt))
                                PKAdminValueRow(title: "Expires", value: AdminFormat.date(item.expiresAt))
                            }
                            .padding(.vertical, 6)
                            Divider()
                        }
                    }
                }
            }
            .padding(16)
        }
        .pkManagementCanvas()
        .task { await load() }
    }

    private func load() async {
        await model.replacementChallenges.load(client: model.client, accountId: accountId)
    }
}

// MARK: - Security Events

struct PKSecurityEventsView: View {
    @Environment(PKManagementModel.self) private var model
    @State private var severity = ""
    @State private var accountId = ""
    @State private var notice: String?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                PKAdminHeaderCard(
                    title: "Security Events",
                    subtitle: "Sanitized protection events and review state.",
                    isLoading: model.securityEvents.isLoading
                ) { Task { await load() } }
                if let error = model.securityEvents.error { PKAdminBanner(text: error, isError: true) }
                if let notice { PKAdminBanner(text: notice, isError: false) }
                PKAdminCard {
                    VStack(spacing: 10) {
                        TextField("Account filter", text: $accountId)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(10)
                            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
                        Picker("Severity", selection: $severity) {
                            Text("All").tag("")
                            Text("Info").tag("info")
                            Text("Low").tag("low")
                            Text("Medium").tag("medium")
                            Text("High").tag("high")
                            Text("Critical").tag("critical")
                        }
                        Button("Apply Filters") { Task { await load() } }
                            .buttonStyle(.bordered)
                    }
                }
                PKAdminCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("\(model.securityEvents.total) Events").font(.headline)
                        if model.securityEvents.events.isEmpty {
                            Text("No security events match these filters.").font(.footnote).foregroundStyle(AppTheme.subtle)
                        }
                        ForEach(model.securityEvents.events) { event in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(event.eventType ?? "—").font(.subheadline.weight(.semibold))
                                    Spacer()
                                    PKAdminPill(text: (event.severity ?? "info").uppercased(), color: PKAdminTint.severity(event.severity))
                                }
                                PKAdminValueRow(title: "When", value: AdminFormat.date(event.createdAt))
                                PKAdminValueRow(title: "Account", value: event.accountId ?? "—")
                                PKAdminValueRow(title: "Device", value: event.deviceId ?? "—")
                                PKAdminValueRow(title: "Actor", value: event.actor ?? "—")
                                PKAdminValueRow(title: "Review", value: (event.reviewStatus ?? "open").uppercased())
                                if let details = event.details {
                                    Text(details.displayText)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(AppTheme.subtle)
                                        .textSelection(.enabled)
                                }
                                if (event.reviewStatus ?? "open") == "open" && model.canAdmin {
                                    HStack(spacing: 8) {
                                        Button("Reviewed") { Task { notice = await model.securityEvents.review(event, status: "reviewed", client: model.client) } }
                                            .buttonStyle(.bordered)
                                        Button("Dismiss") { Task { notice = await model.securityEvents.review(event, status: "dismissed", client: model.client) } }
                                            .buttonStyle(.bordered)
                                    }
                                }
                            }
                            .padding(.vertical, 6)
                            Divider()
                        }
                    }
                }
            }
            .padding(16)
        }
        .pkManagementCanvas()
        .task { await load() }
    }

    private func load() async {
        await model.securityEvents.load(client: model.client, severity: severity, accountId: accountId)
    }
}

// MARK: - Restrictions

struct PKRestrictionsView: View {
    @Environment(PKManagementModel.self) private var model
    @State private var filterAccount = ""
    @State private var filterStatus = ""
    @State private var restrictAccount = ""
    @State private var restrictType = "manual_review"
    @State private var restrictReason = ""
    @State private var notice: String?
    @State private var pendingRestore: AccountRestriction?
    @State private var restoreReason = "review_completed"

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                PKAdminHeaderCard(
                    title: "Account Restrictions",
                    subtitle: "Manual-review restrictions and restore actions.",
                    isLoading: model.restrictions.isLoading
                ) { Task { await load() } }
                if let error = model.restrictions.error { PKAdminBanner(text: error, isError: true) }
                if let notice { PKAdminBanner(text: notice, isError: false) }
                if model.canAdmin {
                    PKAdminCard {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Restrict an Account").font(.headline)
                            TextField("Account identifier (auth0|…)", text: $restrictAccount)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .padding(10)
                                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
                            Picker("Type", selection: $restrictType) {
                                Text("Manual review").tag("manual_review")
                                Text("Abuse review").tag("abuse_review")
                                Text("Payment review").tag("payment_review")
                            }
                            TextField("Required reason", text: $restrictReason)
                                .padding(10)
                                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
                            Button("Restrict Account", role: .destructive) {
                                Task {
                                    notice = await model.restrictions.restrict(accountId: restrictAccount, type: restrictType, reason: restrictReason, client: model.client)
                                    if model.restrictions.error == nil { restrictReason = "" }
                                }
                            }
                            .buttonStyle(.bordered)
                            .disabled(restrictAccount.trimmingCharacters(in: .whitespaces).isEmpty || restrictReason.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }
                } else {
                    PKAdminBanner(text: "Only administrator or owner roles can restrict or restore accounts.", isError: true)
                }
                PKAdminCard {
                    VStack(spacing: 10) {
                        TextField("Filter by account", text: $filterAccount)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(10)
                            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
                        Picker("Status", selection: $filterStatus) {
                            Text("All").tag("")
                            Text("Active").tag("active")
                            Text("Restored").tag("restored")
                        }
                        .pickerStyle(.segmented)
                        Button("Apply Filters") { Task { await load() } }
                            .buttonStyle(.bordered)
                    }
                }
                PKAdminCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("\(model.restrictions.total) Restrictions").font(.headline)
                        if model.restrictions.restrictions.isEmpty {
                            Text("No restrictions match these filters.").font(.footnote).foregroundStyle(AppTheme.subtle)
                        }
                        ForEach(model.restrictions.restrictions) { item in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(item.accountId ?? "—").font(.caption.monospaced().weight(.semibold)).lineLimit(1)
                                    Spacer()
                                    PKAdminPill(text: (item.status ?? "—").uppercased(), color: PKAdminTint.status(item.status))
                                }
                                PKAdminValueRow(title: "Type", value: item.restrictionType ?? "—")
                                PKAdminValueRow(title: "Reason", value: item.reason ?? "—")
                                PKAdminValueRow(title: "Created", value: AdminFormat.date(item.createdAt))
                                PKAdminValueRow(title: "Restored", value: AdminFormat.date(item.restoredAt))
                                if item.status == "active" && model.canAdmin {
                                    Button("Restore") {
                                        restoreReason = "review_completed"
                                        pendingRestore = item
                                    }
                                    .buttonStyle(.bordered)
                                }
                            }
                            .padding(.vertical, 6)
                            Divider()
                        }
                    }
                }
            }
            .padding(16)
        }
        .pkManagementCanvas()
        .task { await load() }
        .alert("Restore Account?", isPresented: Binding(
            get: { pendingRestore != nil },
            set: { if !$0 { pendingRestore = nil } }
        )) {
            TextField("Reason", text: $restoreReason)
            Button("Cancel", role: .cancel) { pendingRestore = nil }
            Button("Restore") { Task { await restorePending() } }
        } message: {
            Text("Restore the active restriction for this account? A required reason is written to the audit log.")
        }
    }

    private func load() async {
        await model.restrictions.load(client: model.client, accountId: filterAccount, status: filterStatus)
    }

    private func restorePending() async {
        guard let item = pendingRestore, let account = item.accountId else { return }
        pendingRestore = nil
        notice = await model.restrictions.restore(accountId: account, reason: restoreReason, client: model.client)
    }
}

// MARK: - Playback Sessions

struct PKPlaybackSessionsView: View {
    @Environment(PKManagementModel.self) private var model
    @State private var accountId = ""
    @State private var status = ""
    @State private var notice: String?
    @State private var pendingRevoke: PlaybackSession?
    @State private var reason = "revoked_by_admin"

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                PKAdminHeaderCard(
                    title: "Playback Sessions",
                    subtitle: "Bounded independent playback leases. Token hashes are never shown.",
                    isLoading: model.playbackSessions.isLoading
                ) { Task { await load() } }
                if let error = model.playbackSessions.error { PKAdminBanner(text: error, isError: true) }
                if let notice { PKAdminBanner(text: notice, isError: false) }
                PKAdminCard {
                    VStack(spacing: 10) {
                        TextField("Account filter", text: $accountId)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(10)
                            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
                        Picker("Status", selection: $status) {
                            Text("All").tag("")
                            Text("Active").tag("active")
                            Text("Released").tag("released")
                            Text("Revoked").tag("revoked")
                            Text("Expired").tag("expired")
                        }
                        Button("Apply Filters") { Task { await load() } }
                            .buttonStyle(.bordered)
                    }
                }
                PKAdminCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("\(model.playbackSessions.total) Sessions").font(.headline)
                        if model.playbackSessions.sessions.isEmpty {
                            Text("No playback sessions match these filters.").font(.footnote).foregroundStyle(AppTheme.subtle)
                        }
                        ForEach(model.playbackSessions.sessions) { session in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(AdminFormat.short(session.id, limit: 18)).font(.subheadline.monospaced())
                                    Spacer()
                                    PKAdminPill(text: (session.status ?? "—").uppercased(), color: PKAdminTint.status(session.status))
                                }
                                PKAdminValueRow(title: "Account", value: session.accountId ?? "—")
                                PKAdminValueRow(title: "Device", value: session.deviceId ?? "—")
                                PKAdminValueRow(title: "Acquired", value: AdminFormat.date(session.acquiredAt))
                                PKAdminValueRow(title: "Expires", value: AdminFormat.date(session.expiresAt))
                                PKAdminValueRow(title: "Released", value: AdminFormat.date(session.releasedAt))
                                if session.status == "active" && model.canSupport {
                                    Button("Revoke Session", role: .destructive) {
                                        reason = "revoked_by_admin"
                                        pendingRevoke = session
                                    }
                                    .buttonStyle(.bordered)
                                }
                            }
                            .padding(.vertical, 6)
                            Divider()
                        }
                    }
                }
            }
            .padding(16)
        }
        .pkManagementCanvas()
        .task { await load() }
        .alert("Revoke Playback Session?", isPresented: Binding(
            get: { pendingRevoke != nil },
            set: { if !$0 { pendingRevoke = nil } }
        )) {
            TextField("Reason", text: $reason)
            Button("Cancel", role: .cancel) { pendingRevoke = nil }
            Button("Revoke", role: .destructive) { Task { await revokePending() } }
        } message: {
            Text("Revoke this active playback lease immediately? The device must acquire a new session.")
        }
    }

    private func load() async {
        await model.playbackSessions.load(client: model.client, accountId: accountId, status: status)
    }

    private func revokePending() async {
        guard let session = pendingRevoke else { return }
        pendingRevoke = nil
        notice = await model.playbackSessions.revoke(session, reason: reason, client: model.client)
    }
}

// MARK: - Jobs

struct PKJobsView: View {
    @Environment(PKManagementModel.self) private var model
    @State private var status = ""

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                PKAdminHeaderCard(
                    title: "Jobs",
                    subtitle: "Batch administration job status and sanitized results.",
                    isLoading: model.jobs.isLoading
                ) { Task { await load() } }
                if let error = model.jobs.error { PKAdminBanner(text: error, isError: true) }
                PKAdminCard {
                    VStack(spacing: 10) {
                        Picker("Status", selection: $status) {
                            Text("All").tag("")
                            Text("Pending").tag("pending")
                            Text("Running").tag("running")
                            Text("Completed").tag("completed")
                            Text("Partial").tag("partial")
                            Text("Failed").tag("failed")
                        }
                        Button("Apply Filter") { Task { await load() } }
                            .buttonStyle(.bordered)
                    }
                }
                PKAdminCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("\(model.jobs.total) Jobs").font(.headline)
                        if model.jobs.jobs.isEmpty {
                            Text("No admin jobs match this filter.").font(.footnote).foregroundStyle(AppTheme.subtle)
                        }
                        ForEach(model.jobs.jobs) { job in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(job.action ?? "—").font(.subheadline.weight(.semibold))
                                    Spacer()
                                    PKAdminPill(text: (job.status ?? "—").uppercased(), color: PKAdminTint.status(job.status))
                                }
                                PKAdminValueRow(title: "Job", value: job.id)
                                PKAdminValueRow(title: "Progress", value: "\(job.completed ?? 0) / \(job.total ?? 0)")
                                PKAdminValueRow(title: "Created", value: AdminFormat.date(job.createdAt))
                                Button("Inspect") { Task { await model.jobs.loadDetail(id: job.id, client: model.client) } }
                                    .buttonStyle(.bordered)
                            }
                            .padding(.vertical, 6)
                            Divider()
                        }
                    }
                }
                if let job = model.jobs.selectedJob {
                    PKAdminCard {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("Job Detail").font(.headline)
                                Spacer()
                                PKAdminPill(text: (job.status ?? "—").uppercased(), color: PKAdminTint.status(job.status))
                            }
                            PKAdminValueRow(title: "Job ID", value: job.id)
                            PKAdminValueRow(title: "Action", value: job.action ?? "—")
                            PKAdminValueRow(title: "Actor", value: job.actorUserId ?? "—")
                            PKAdminValueRow(title: "Updated", value: AdminFormat.date(job.updatedAt))
                            Text("Sanitized Results").font(.subheadline.weight(.semibold))
                            Text(job.results?.displayText ?? "—")
                                .font(.caption2.monospaced())
                                .textSelection(.enabled)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
            }
            .padding(16)
        }
        .pkManagementCanvas()
        .task { await load() }
    }

    private func load() async {
        await model.jobs.load(client: model.client, status: status)
    }
}

// MARK: - Atomic RPCs

struct PKAtomicRPCsView: View {
    @Environment(AdminAuthManager.self) private var auth
    @Environment(PKManagementModel.self) private var model
    @State private var operation: AtomicRPCOperation = .revokeKeyCascade
    @State private var accountId = ""
    @State private var targetId = ""
    @State private var reason = ""
    @State private var restrictionType = "manual_review"
    @State private var password = ""
    @State private var showConfirm = false
    @State private var notice: String?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                PKAdminHeaderCard(
                    title: "Atomic RPCs",
                    subtitle: "Run supported atomic database operations through gated Management API routes. Every mutation uses an Idempotency-Key and writes an audit record.",
                    isLoading: model.atomicRPCs.isRunning
                ) { }
                if let error = model.atomicRPCs.error { PKAdminBanner(text: error, isError: true) }
                if let notice { PKAdminBanner(text: notice, isError: false) }
                PKAdminCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Picker("Operation", selection: $operation) {
                            ForEach(AtomicRPCOperation.allCases) { item in
                                Text(item.title).tag(item)
                            }
                        }
                        HStack(spacing: 6) {
                            Text(operation.rawValue).font(.caption2.monospaced()).foregroundStyle(AppTheme.subtle)
                            Spacer()
                            PKAdminPill(text: operation.minimumRole.uppercased(), color: operation.minimumRole == "admin" ? .orange : .green)
                        }
                        Text(operation.detail).font(.footnote).foregroundStyle(AppTheme.subtle)
                        if needsAccount {
                            inputField("Account identifier (auth0|…)", text: $accountId)
                        }
                        if needsTarget {
                            inputField(targetLabel, text: $targetId)
                        }
                        if needsReason {
                            inputField(reasonLabel, text: $reason)
                        }
                        if operation == .restrictAccount {
                            inputField("Restriction type", text: $restrictionType)
                        }
                        if operation.requiresStepUp {
                            Text("Owner role and fresh password confirmation are required. The new secret appears once on the Credential Registry view.")
                                .font(.caption)
                                .foregroundStyle(AppTheme.subtle)
                        }
                        Button {
                            password = ""
                            showConfirm = true
                        } label: {
                            Label(model.atomicRPCs.isRunning ? "Running…" : "Run Operation", systemImage: "bolt.fill")
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(operation == .restoreAccount ? .accentColor : .red)
                        .disabled(model.atomicRPCs.isRunning || !inputsValid)
                    }
                }
                PKAdminCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Result History").font(.headline)
                        if model.atomicRPCs.results.isEmpty {
                            Text("No operations run in this session.").font(.footnote).foregroundStyle(AppTheme.subtle)
                        }
                        ForEach(model.atomicRPCs.results) { result in
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: result.success ? "checkmark.circle.fill" : "xmark.octagon.fill")
                                    .foregroundStyle(result.success ? .green : .red)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(result.operation).font(.caption.monospaced().weight(.semibold))
                                    Text(result.message).font(.footnote)
                                }
                                Spacer()
                            }
                            Divider()
                        }
                    }
                }
            }
            .padding(16)
        }
        .pkManagementCanvas()
        .alert("Confirm \(operation.title)?", isPresented: $showConfirm) {
            if operation.requiresStepUp {
                SecureField("Administrator password", text: $password)
            }
            Button("Cancel", role: .cancel) {}
            Button("Run", role: .destructive) { Task { await execute() } }
        } message: {
            Text("\(operation.detail) This writes an audit record and cannot be undone automatically.")
        }
    }

    private func inputField(_ placeholder: String, text: Binding<String>) -> some View {
        TextField(placeholder, text: text)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .padding(10)
            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
    }

    private var needsAccount: Bool {
        operation == .removeDeviceBinding || operation == .restrictAccount || operation == .restoreAccount
    }

    private var needsTarget: Bool {
        operation == .removeDeviceBinding || operation == .revokeKeyCascade || operation == .revokePlaybackSession
    }

    private var needsReason: Bool {
        operation == .rotateCredential || operation == .revokeCredential || operation == .removeDeviceBinding || operation == .revokeKeyCascade || operation == .revokePlaybackSession || operation == .restrictAccount || operation == .restoreAccount
    }

    private var targetLabel: String {
        switch operation {
        case .removeDeviceBinding: return "Binding ID or device ID"
        case .revokeKeyCascade: return "License key ID"
        case .revokePlaybackSession: return "Playback session ID"
        default: return "Target ID"
        }
    }

    private var reasonLabel: String {
        operation == .restrictAccount || operation == .restoreAccount ? "Required reason" : "Reason (optional)"
    }

    private var inputsValid: Bool {
        let hasAccount = !needsAccount || !accountId.trimmingCharacters(in: .whitespaces).isEmpty
        let hasTarget = !needsTarget || !targetId.trimmingCharacters(in: .whitespaces).isEmpty
        let hasReason = !(operation == .restrictAccount || operation == .restoreAccount) || !reason.trimmingCharacters(in: .whitespaces).isEmpty
        return hasAccount && hasTarget && hasReason
    }

    private func execute() async {
        var stepUp: String?
        if operation.requiresStepUp {
            do {
                let token = try await auth.reauthenticate(password: password)
                await model.setToken(token)
                stepUp = token
            } catch {
                model.atomicRPCs.error = error.localizedDescription
                return
            }
            password = ""
        }
        let result = await model.atomicRPCs.execute(
            operation,
            accountId: accountId,
            targetId: targetId,
            reason: reason,
            restrictionType: restrictionType,
            stepUpToken: stepUp,
            client: model.client
        )
        notice = result.message
        if result.success {
            reason = ""
            if operation != .removeDeviceBinding { targetId = "" }
        }
    }
}
