import SwiftUI

struct RestrictionsView: View {
    @Environment(ManagementModel.self) private var model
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
            VStack(alignment: .leading, spacing: 18) {
                AdminPageHeader(
                    title: "Account Restrictions",
                    subtitle: "Manual-review restrictions. Restricting blocks protected account actions; restoring ends the active restriction.",
                    isLoading: model.restrictions.isLoading
                ) {
                    Task { await load() }
                }
                if let error = model.restrictions.error { AdminNotice(text: error, isError: true) }
                if let notice { AdminNotice(text: notice, isError: false) }

                if model.canAdmin {
                    AdminCard {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Restrict an Account").font(.headline)
                            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                                GridRow {
                                    TextField("Account identifier (auth0|…)", text: $restrictAccount)
                                    Picker("Type", selection: $restrictType) {
                                        Text("Manual review").tag("manual_review")
                                        Text("Abuse review").tag("abuse_review")
                                        Text("Payment review").tag("payment_review")
                                    }
                                    .frame(width: 190)
                                }
                                GridRow {
                                    TextField("Required reason", text: $restrictReason)
                                        .gridCellColumns(2)
                                }
                            }
                            Button("Restrict Account", role: .destructive) {
                                Task {
                                    notice = await model.restrictions.restrict(
                                        accountId: restrictAccount,
                                        type: restrictType,
                                        reason: restrictReason,
                                        client: model.client
                                    )
                                    if model.restrictions.error == nil { restrictReason = "" }
                                }
                            }
                            .disabled(restrictAccount.trimmingCharacters(in: .whitespaces).isEmpty || restrictReason.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }
                } else {
                    AdminNotice(text: "Only administrator or owner roles can restrict or restore accounts.", isError: true)
                }

                AdminCard {
                    HStack(spacing: 12) {
                        TextField("Filter by account identifier", text: $filterAccount)
                        Picker("Status", selection: $filterStatus) {
                            Text("All").tag("")
                            Text("Active").tag("active")
                            Text("Restored").tag("restored")
                        }
                        .frame(width: 150)
                        Button("Apply Filters") { Task { await load() } }
                    }
                }

                AdminCard {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Restriction Records").font(.headline)
                            Spacer()
                            Text("\(model.restrictions.total) total").font(.caption).foregroundStyle(.secondary)
                        }
                        if model.restrictions.restrictions.isEmpty {
                            Text("No restrictions match these filters.").font(.callout).foregroundStyle(.secondary)
                        } else {
                            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                                GridRow {
                                    Text("Account").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Type").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Reason").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Status").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Created").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Restored").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Actions").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                }
                                Divider()
                                ForEach(model.restrictions.restrictions) { item in
                                    GridRow {
                                        Text(AdminFormat.short(item.accountId, limit: 20)).font(.caption.monospaced()).help(item.accountId ?? "")
                                        Text(item.restrictionType ?? "—").font(.caption)
                                        Text(item.reason ?? "—").font(.caption).lineLimit(3)
                                        AdminPill(text: (item.status ?? "—").uppercased(), color: AdminTint.status(item.status))
                                        Text(AdminFormat.date(item.createdAt)).font(.caption)
                                        Text(AdminFormat.date(item.restoredAt)).font(.caption)
                                        if item.status == "active" && model.canAdmin {
                                            Button("Restore") {
                                                restoreReason = "review_completed"
                                                pendingRestore = item
                                            }
                                            .controlSize(.small)
                                        } else {
                                            Text(item.restoreReason ?? "—").font(.caption).lineLimit(2)
                                        }
                                    }
                                    Divider().opacity(0.4)
                                }
                            }
                        }
                    }
                }
            }
        }
        .task { await load() }
        .alert("Restore Account?", isPresented: Binding(
            get: { pendingRestore != nil },
            set: { if !$0 { pendingRestore = nil } }
        )) {
            TextField("Reason", text: $restoreReason)
            Button("Cancel", role: .cancel) { pendingRestore = nil }
            Button("Restore") { Task { await restorePending() } }
        } message: {
            Text("Restore the active restriction for \(pendingRestore?.accountId ?? "this account")? A required reason is written to the admin audit log.")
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
