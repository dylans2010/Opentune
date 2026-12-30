import SwiftUI

struct PlaybackSessionsView: View {
    @Environment(ManagementModel.self) private var model
    @State private var accountId = ""
    @State private var status = ""
    @State private var notice: String?
    @State private var pendingRevoke: PlaybackSession?
    @State private var reason = "revoked_by_admin"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                AdminPageHeader(
                    title: "Playback Sessions",
                    subtitle: "Bounded independent playback leases. Lease token hashes are never returned by the admin API.",
                    isLoading: model.playbackSessions.isLoading
                ) {
                    Task { await load() }
                }
                if let error = model.playbackSessions.error { AdminNotice(text: error, isError: true) }
                if let notice { AdminNotice(text: notice, isError: false) }

                AdminCard {
                    HStack(spacing: 12) {
                        TextField("Filter by account identifier", text: $accountId)
                        Picker("Status", selection: $status) {
                            Text("All").tag("")
                            Text("Active").tag("active")
                            Text("Released").tag("released")
                            Text("Revoked").tag("revoked")
                            Text("Expired").tag("expired")
                        }
                        .frame(width: 150)
                        Button("Apply Filters") { Task { await load() } }
                    }
                }

                AdminCard {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Playback Leases").font(.headline)
                            Spacer()
                            Text("\(model.playbackSessions.total) total").font(.caption).foregroundStyle(.secondary)
                        }
                        if model.playbackSessions.sessions.isEmpty {
                            Text("No playback sessions match these filters.").font(.callout).foregroundStyle(.secondary)
                        } else {
                            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                                GridRow {
                                    Text("Session").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Account").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Device").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Status").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Acquired").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Expires").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Released").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Actions").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                }
                                Divider()
                                ForEach(model.playbackSessions.sessions) { session in
                                    GridRow {
                                        Text(AdminFormat.short(session.id, limit: 14)).font(.caption.monospaced()).help(session.id)
                                        Text(AdminFormat.short(session.accountId, limit: 18)).font(.caption.monospaced()).help(session.accountId ?? "")
                                        Text(AdminFormat.short(session.deviceId, limit: 16)).font(.caption.monospaced()).help(session.deviceId ?? "")
                                        AdminPill(text: (session.status ?? "—").uppercased(), color: AdminTint.status(session.status))
                                        Text(AdminFormat.date(session.acquiredAt)).font(.caption)
                                        Text(AdminFormat.date(session.expiresAt)).font(.caption)
                                        Text(AdminFormat.date(session.releasedAt)).font(.caption)
                                        if session.status == "active" && model.canSupport {
                                            Button("Revoke", role: .destructive) {
                                                reason = "revoked_by_admin"
                                                pendingRevoke = session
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
        }
        .task { await load() }
        .alert("Revoke Playback Session?", isPresented: Binding(
            get: { pendingRevoke != nil },
            set: { if !$0 { pendingRevoke = nil } }
        )) {
            TextField("Reason", text: $reason)
            Button("Cancel", role: .cancel) { pendingRevoke = nil }
            Button("Revoke", role: .destructive) { Task { await revokePending() } }
        } message: {
            Text("Revoke this active playback lease immediately? The device must acquire a new session to play protected content.")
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
