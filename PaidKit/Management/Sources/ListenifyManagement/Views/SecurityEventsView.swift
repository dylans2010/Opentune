import SwiftUI

struct SecurityEventsView: View {
    @Environment(ManagementModel.self) private var model
    @State private var severity = ""
    @State private var accountId = ""
    @State private var notice: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                AdminPageHeader(
                    title: "Security Events",
                    subtitle: "Sanitized protection events with review state. Events never include raw keys, credentials or proof nonces.",
                    isLoading: model.securityEvents.isLoading
                ) {
                    Task { await load() }
                }
                if let error = model.securityEvents.error { AdminNotice(text: error, isError: true) }
                if let notice { AdminNotice(text: notice, isError: false) }

                AdminCard {
                    HStack(spacing: 12) {
                        TextField("Filter by account identifier", text: $accountId)
                        Picker("Severity", selection: $severity) {
                            Text("All").tag("")
                            Text("Info").tag("info")
                            Text("Low").tag("low")
                            Text("Medium").tag("medium")
                            Text("High").tag("high")
                            Text("Critical").tag("critical")
                        }
                        .frame(width: 150)
                        Button("Apply Filters") { Task { await load() } }
                    }
                }

                AdminCard {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Events").font(.headline)
                            Spacer()
                            Text("\(model.securityEvents.total) total").font(.caption).foregroundStyle(.secondary)
                        }
                        if model.securityEvents.events.isEmpty {
                            Text("No security events match these filters.").font(.callout).foregroundStyle(.secondary)
                        } else {
                            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                                GridRow {
                                    Text("When").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Severity").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Event").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Account").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Device").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Actor").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Review").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Details").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Actions").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                }
                                Divider()
                                ForEach(model.securityEvents.events) { event in
                                    GridRow {
                                        Text(AdminFormat.date(event.createdAt)).font(.caption)
                                        AdminPill(text: (event.severity ?? "info").uppercased(), color: AdminTint.severity(event.severity))
                                        Text(event.eventType ?? "—").font(.caption.weight(.medium))
                                        Text(AdminFormat.short(event.accountId, limit: 18)).font(.caption.monospaced()).help(event.accountId ?? "")
                                        Text(AdminFormat.short(event.deviceId, limit: 14)).font(.caption.monospaced()).help(event.deviceId ?? "")
                                        Text(event.actor ?? "—").font(.caption).lineLimit(2)
                                        AdminPill(text: (event.reviewStatus ?? "open").uppercased(), color: AdminTint.status(event.reviewStatus))
                                        Text(event.details?.displayText ?? "—")
                                            .font(.caption2.monospaced())
                                            .lineLimit(2)
                                            .textSelection(.enabled)
                                        if (event.reviewStatus ?? "open") == "open" && model.canAdmin {
                                            HStack(spacing: 4) {
                                                Button("Reviewed") { Task { await review(event, "reviewed") } }.controlSize(.small)
                                                Button("Dismiss") { Task { await review(event, "dismissed") } }.controlSize(.small)
                                            }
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
    }

    private func load() async {
        await model.securityEvents.load(client: model.client, severity: severity, accountId: accountId)
    }

    private func review(_ event: SecurityEvent, _ status: String) async {
        notice = await model.securityEvents.review(event, status: status, client: model.client)
    }
}
