import AppKit
import SwiftUI

private enum FulfillmentActionKind: String, Identifiable {
    case reconcile, retry
    var id: String { rawValue }
    var title: String { self == .reconcile ? "Reconcile Fulfillment?" : "Retry Fulfillment?" }
}

private struct PendingFulfillmentAction: Identifiable {
    let id = UUID()
    let kind: FulfillmentActionKind
    let fulfillment: Fulfillment
}

struct FulfillmentsView: View {
    @Environment(ManagementModel.self) private var model
    @State private var accountId = ""
    @State private var status = ""
    @State private var notice: String?
    @State private var pending: PendingFulfillmentAction?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                AdminPageHeader(
                    title: "Fulfillments",
                    subtitle: "Verified fulfillment families, issued key references and bounded reconcile or retry actions.",
                    isLoading: model.fulfillments.isLoading
                ) {
                    Task { await load() }
                }
                if let error = model.fulfillments.error { AdminNotice(text: error, isError: true) }
                if let notice { AdminNotice(text: notice, isError: false) }

                if let key = model.fulfillments.oneTimeKey {
                    AdminCard {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("New Activation Key — Copy Now", systemImage: "key.fill")
                                .font(.headline)
                                .foregroundStyle(.orange)
                            if let warning = model.fulfillments.oneTimeWarning {
                                Text(warning).font(.callout).foregroundStyle(.secondary)
                            }
                            Text(key.key ?? "—")
                                .font(.system(.callout, design: .monospaced))
                                .textSelection(.enabled)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.black.opacity(0.18), in: RoundedRectangle(cornerRadius: 8))
                            Text("Masked key: \(key.maskedKey ?? "—")").font(.caption.monospaced()).foregroundStyle(.secondary)
                            HStack {
                                Button {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(key.key ?? "", forType: .string)
                                    notice = "Activation key copied."
                                } label: {
                                    Label("Copy Key", systemImage: "doc.on.doc")
                                }
                                .buttonStyle(.borderedProminent)
                                Button("Hide Key", role: .destructive) {
                                    model.fulfillments.clearOneTimeKey()
                                }
                            }
                        }
                    }
                }

                AdminCard {
                    HStack(spacing: 12) {
                        TextField("Filter by account identifier", text: $accountId)
                        Picker("Status", selection: $status) {
                            Text("All").tag("")
                            Text("Eligible").tag("eligible")
                            Text("Issued").tag("issued")
                            Text("Superseded").tag("superseded")
                            Text("Revoked").tag("revoked")
                            Text("Failed").tag("failed")
                        }
                        .frame(width: 160)
                        Button("Apply Filters") { Task { await load() } }
                    }
                }

                AdminCard {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Fulfillment Records").font(.headline)
                            Spacer()
                            Text("\(model.fulfillments.total) total").font(.caption).foregroundStyle(.secondary)
                        }
                        if model.fulfillments.fulfillments.isEmpty {
                            Text("No fulfillment records match these filters.").font(.callout).foregroundStyle(.secondary)
                        } else {
                            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                                GridRow {
                                    Text("Account").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Source / Ref").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Plan").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Status").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Key").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Issued").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Actions").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                }
                                Divider()
                                ForEach(model.fulfillments.fulfillments) { item in
                                    GridRow {
                                        Text(AdminFormat.short(item.accountId, limit: 18)).font(.caption.monospaced()).help(item.accountId ?? "")
                                        Text("\(item.source ?? "—") · \(AdminFormat.short(item.sourceRef, limit: 20))")
                                            .font(.caption)
                                            .help(item.sourceRef ?? "")
                                        Text(item.planId ?? "—").font(.caption)
                                        AdminPill(text: (item.status ?? "—").uppercased(), color: AdminTint.status(item.status))
                                        Text(AdminFormat.short(item.licenseKeyId, limit: 12)).font(.caption.monospaced()).help(item.licenseKeyId ?? "")
                                        Text(AdminFormat.date(item.issuedAt)).font(.caption)
                                        HStack(spacing: 6) {
                                            Button("Inspect") { Task { await model.fulfillments.loadDetail(id: item.id, client: model.client) } }
                                                .controlSize(.small)
                                            if model.canAdmin {
                                                Button("Reconcile") {
                                                    pending = PendingFulfillmentAction(kind: .reconcile, fulfillment: item)
                                                }
                                                .controlSize(.small)
                                                if item.status != "issued" {
                                                    Button("Retry") {
                                                        pending = PendingFulfillmentAction(kind: .retry, fulfillment: item)
                                                    }
                                                    .controlSize(.small)
                                                }
                                            }
                                        }
                                    }
                                    Divider().opacity(0.4)
                                }
                            }
                        }
                    }
                }

                if let detail = model.fulfillments.detail {
                    AdminCard {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("Fulfillment Detail").font(.headline)
                                Spacer()
                                AdminPill(text: (detail.status ?? "—").uppercased(), color: AdminTint.status(detail.status))
                            }
                            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 8) {
                                GridRow { AdminKeyValue(title: "Fulfillment", value: detail.id); AdminKeyValue(title: "Account", value: detail.accountId ?? "—") }
                                GridRow { AdminKeyValue(title: "Source", value: detail.source ?? "—"); AdminKeyValue(title: "Source Reference", value: detail.sourceRef ?? "—") }
                                GridRow { AdminKeyValue(title: "Plan", value: detail.planId ?? "—"); AdminKeyValue(title: "License Key", value: detail.licenseKeyId ?? "—") }
                                GridRow { AdminKeyValue(title: "Last Error", value: detail.lastErrorCode ?? "—"); AdminKeyValue(title: "Updated", value: AdminFormat.date(detail.updatedAt)) }
                            }
                            if !model.fulfillments.detailBindings.isEmpty {
                                Divider()
                                Text("Linked Device Bindings").font(.subheadline.weight(.semibold))
                                ForEach(model.fulfillments.detailBindings) { binding in
                                    HStack {
                                        Text(AdminFormat.short(binding.deviceId, limit: 16)).font(.caption.monospaced())
                                        Text(binding.deviceName ?? "—").font(.caption)
                                        Spacer()
                                        AdminPill(text: (binding.status ?? "—").uppercased(), color: AdminTint.status(binding.status))
                                        Text(AdminFormat.date(binding.activatedAt)).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Divider().opacity(0.3)
                                }
                            }
                        }
                    }
                }
            }
        }
        .task { await load() }
        .alert(pending?.kind.title ?? "Confirm", isPresented: Binding(
            get: { pending != nil },
            set: { if !$0 { pending = nil } }
        )) {
            Button("Cancel", role: .cancel) { pending = nil }
            Button("Confirm") { Task { await performPending() } }
        } message: {
            if let pending {
                Text(pending.kind == .reconcile
                     ? "Re-verify the linked Patreon membership and repair approved fulfillment state for this account?"
                     : "Retry safe key issuance for this fulfillment? An issued key is never shown again.")
            }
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
