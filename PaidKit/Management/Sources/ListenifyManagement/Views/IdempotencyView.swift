import SwiftUI

struct IdempotencyView: View {
    @Environment(ManagementModel.self) private var model
    @State private var scope = ""
    @State private var status = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                AdminPageHeader(
                    title: "Idempotency",
                    subtitle: "Durable mutating-request records. Response bodies stay private so one-time secrets and keys cannot leak here.",
                    isLoading: model.idempotency.isLoading
                ) {
                    Task { await load() }
                }
                if let error = model.idempotency.error { AdminNotice(text: error, isError: true) }

                AdminCard {
                    HStack(spacing: 12) {
                        TextField("Scope (for example admin.keys.create)", text: $scope)
                        Picker("Status", selection: $status) {
                            Text("All").tag("")
                            Text("In progress").tag("in_progress")
                            Text("Completed").tag("completed")
                        }
                        .frame(width: 180)
                        Button("Apply Filters") { Task { await load() } }
                    }
                }

                AdminCard {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Records").font(.headline)
                            Spacer()
                            Text("\(model.idempotency.total) total").font(.caption).foregroundStyle(.secondary)
                        }
                        if model.idempotency.records.isEmpty {
                            Text("No idempotency records match these filters.").font(.callout).foregroundStyle(.secondary)
                        } else {
                            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                                GridRow {
                                    Text("Scope").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Actor").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Key").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Status").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("HTTP").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Created").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Expires").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                }
                                Divider()
                                ForEach(model.idempotency.records) { record in
                                    GridRow {
                                        Text(record.scope).font(.caption.monospaced())
                                        Text(AdminFormat.short(record.actorKey, limit: 16)).font(.caption.monospaced()).help(record.actorKey)
                                        Text(AdminFormat.short(record.idempotencyKey, limit: 18)).font(.caption.monospaced()).help(record.idempotencyKey)
                                        AdminPill(text: (record.status ?? "—").uppercased(), color: AdminTint.status(record.status))
                                        Text(record.statusCode.map(String.init) ?? "—").font(.caption.monospaced())
                                        Text(AdminFormat.date(record.createdAt)).font(.caption)
                                        Text(AdminFormat.date(record.expiresAt)).font(.caption)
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
        await model.idempotency.load(client: model.client, scope: scope, status: status)
    }
}
