import SwiftUI

private enum DeviceTab: String, CaseIterable, Identifiable {
    case registrations = "Registrations"
    case challenges = "Proof Challenges"
    case bindings = "Bindings"
    var id: String { rawValue }
}

struct DeviceRegistryView: View {
    @Environment(ManagementModel.self) private var model
    @State private var tab: DeviceTab = .registrations
    @State private var accountId = ""
    @State private var status = ""
    @State private var pendingRemoval: DeviceBinding?
    @State private var reason = "removed_by_admin"
    @State private var notice: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                AdminPageHeader(
                    title: "Device Registry",
                    subtitle: "Trusted installation registrations, Ed25519 proof challenges and paid device bindings. Proof nonces are never returned by the admin API.",
                    isLoading: model.devices.isLoading
                ) {
                    Task { await load() }
                }
                if let error = model.devices.error { AdminNotice(text: error, isError: true) }
                if let notice { AdminNotice(text: notice, isError: false) }

                AdminCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Picker("View", selection: $tab) {
                            ForEach(DeviceTab.allCases) { item in Text(item.rawValue).tag(item) }
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 460)
                        HStack(spacing: 12) {
                            TextField("Filter by account identifier", text: $accountId)
                            Picker("Status", selection: $status) {
                                Text("All").tag("")
                                Text("Active").tag("active")
                                Text("Revoked").tag("revoked")
                                Text("Removed").tag("removed")
                                Text("Replaced").tag("replaced")
                            }
                            .frame(width: 160)
                            Button("Apply Filters") { Task { await load() } }
                        }
                    }
                }

                switch tab {
                case .registrations: registrationsTable
                case .challenges: challengesTable
                case .bindings: bindingsTable
                }
            }
        }
        .task { await load() }
        .alert("Remove Device Binding?", isPresented: Binding(
            get: { pendingRemoval != nil },
            set: { if !$0 { pendingRemoval = nil } }
        )) {
            TextField("Reason", text: $reason)
            Button("Cancel", role: .cancel) { pendingRemoval = nil }
            Button("Remove", role: .destructive) { Task { await removePending() } }
        } message: {
            Text("This frees one device slot and revokes active playback leases for this device. It does not change billing or grant a refund.")
        }
    }

    private var registrationsTable: some View {
        AdminCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Device Registrations").font(.headline)
                    Spacer()
                    Text("\(model.devices.registrationsTotal) total").font(.caption).foregroundStyle(.secondary)
                }
                if model.devices.registrations.isEmpty {
                    Text("No registered devices match these filters.").font(.callout).foregroundStyle(.secondary)
                } else {
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                        GridRow {
                            Text("Device").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Text("Account").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Text("Platform").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Text("Name").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Text("Status").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Text("Registered").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Text("Last Seen").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Text("Public Key").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        }
                        Divider()
                        ForEach(model.devices.registrations) { item in
                            GridRow {
                                Text(AdminFormat.short(item.deviceId, limit: 16)).font(.caption.monospaced()).help(item.deviceId)
                                Text(AdminFormat.short(item.accountId, limit: 18)).font(.caption.monospaced()).help(item.accountId ?? "")
                                Text(item.platform ?? "—").font(.caption)
                                Text(item.deviceName ?? "—").font(.caption)
                                AdminPill(text: (item.status ?? "—").uppercased(), color: AdminTint.status(item.status))
                                Text(AdminFormat.date(item.registeredAt)).font(.caption)
                                Text(AdminFormat.date(item.lastSeenAt)).font(.caption)
                                Text(AdminFormat.short(item.installationPublicKey, limit: 16)).font(.caption2.monospaced()).help(item.installationPublicKey ?? "")
                            }
                            Divider().opacity(0.4)
                        }
                    }
                }
            }
        }
    }

    private var challengesTable: some View {
        AdminCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Device Proof Challenges").font(.headline)
                    Spacer()
                    Text("\(model.devices.challengesTotal) total").font(.caption).foregroundStyle(.secondary)
                }
                if model.devices.challenges.isEmpty {
                    Text("No device proof challenges match these filters.").font(.callout).foregroundStyle(.secondary)
                } else {
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                        GridRow {
                            Text("Challenge").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Text("Account").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Text("Device").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Text("Purpose").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Text("Created").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Text("Expires").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Text("Consumed").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        }
                        Divider()
                        ForEach(model.devices.challenges) { item in
                            GridRow {
                                Text(AdminFormat.short(item.id, limit: 14)).font(.caption.monospaced()).help(item.id)
                                Text(AdminFormat.short(item.accountId, limit: 18)).font(.caption.monospaced()).help(item.accountId ?? "")
                                Text(AdminFormat.short(item.deviceId, limit: 16)).font(.caption.monospaced()).help(item.deviceId ?? "")
                                Text(item.purpose ?? "—").font(.caption)
                                Text(AdminFormat.date(item.createdAt)).font(.caption)
                                Text(AdminFormat.date(item.expiresAt)).font(.caption)
                                Text(item.consumedAt == nil ? "No" : AdminFormat.date(item.consumedAt)).font(.caption)
                            }
                            Divider().opacity(0.4)
                        }
                    }
                }
            }
        }
    }

    private var bindingsTable: some View {
        AdminCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Device Bindings").font(.headline)
                    Spacer()
                    Text("\(model.devices.bindingsTotal) total").font(.caption).foregroundStyle(.secondary)
                }
                if model.devices.bindings.isEmpty {
                    Text("No device bindings match these filters.").font(.callout).foregroundStyle(.secondary)
                } else {
                    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                        GridRow {
                            Text("Binding").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Text("Account").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Text("Device").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Text("Name / Platform").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Text("Status").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Text("Activated").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Text("Removed").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Text("").font(.caption)
                        }
                        Divider()
                        ForEach(model.devices.bindings) { item in
                            GridRow {
                                Text(AdminFormat.short(item.id, limit: 14)).font(.caption.monospaced()).help(item.id)
                                Text(AdminFormat.short(item.accountId, limit: 18)).font(.caption.monospaced()).help(item.accountId ?? "")
                                Text(AdminFormat.short(item.deviceId, limit: 16)).font(.caption.monospaced()).help(item.deviceId ?? "")
                                Text("\(item.deviceName ?? "—") · \(item.platform ?? "—")").font(.caption)
                                AdminPill(text: (item.status ?? "—").uppercased(), color: AdminTint.status(item.status))
                                Text(AdminFormat.date(item.activatedAt)).font(.caption)
                                Text(item.removedAt == nil ? (item.removalReason ?? "—") : AdminFormat.date(item.removedAt)).font(.caption)
                                if item.status == "active" && model.canSupport {
                                    Button("Remove", role: .destructive) {
                                        reason = "removed_by_admin"
                                        pendingRemoval = item
                                    }
                                    .controlSize(.small)
                                } else {
                                    Text("—").font(.caption)
                                }
                            }
                            Divider().opacity(0.4)
                        }
                    }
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
