import SwiftUI

struct JobsView: View {
    @Environment(ManagementModel.self) private var model
    @State private var status = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                AdminPageHeader(
                    title: "Jobs",
                    subtitle: "Batch administration job status and sanitized result metadata.",
                    isLoading: model.jobs.isLoading
                ) {
                    Task { await load() }
                }
                if let error = model.jobs.error { AdminNotice(text: error, isError: true) }

                AdminCard {
                    HStack(spacing: 12) {
                        Picker("Status", selection: $status) {
                            Text("All").tag("")
                            Text("Pending").tag("pending")
                            Text("Running").tag("running")
                            Text("Completed").tag("completed")
                            Text("Partial").tag("partial")
                            Text("Failed").tag("failed")
                        }
                        .frame(width: 180)
                        Button("Apply Filter") { Task { await load() } }
                    }
                }

                AdminCard {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Admin Jobs").font(.headline)
                            Spacer()
                            Text("\(model.jobs.total) total").font(.caption).foregroundStyle(.secondary)
                        }
                        if model.jobs.jobs.isEmpty {
                            Text("No admin jobs match this filter.").font(.callout).foregroundStyle(.secondary)
                        } else {
                            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                                GridRow {
                                    Text("Job").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Action").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Status").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Progress").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Created").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Updated").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("").font(.caption)
                                }
                                Divider()
                                ForEach(model.jobs.jobs) { job in
                                    GridRow {
                                        Text(AdminFormat.short(job.id, limit: 14)).font(.caption.monospaced()).help(job.id)
                                        Text(job.action ?? "—").font(.caption)
                                        AdminPill(text: (job.status ?? "—").uppercased(), color: AdminTint.status(job.status))
                                        Text("\(job.completed ?? 0) / \(job.total ?? 0)").font(.caption.monospaced())
                                        Text(AdminFormat.date(job.createdAt)).font(.caption)
                                        Text(AdminFormat.date(job.updatedAt)).font(.caption)
                                        Button("Inspect") { Task { await model.jobs.loadDetail(id: job.id, client: model.client) } }
                                            .controlSize(.small)
                                    }
                                    Divider().opacity(0.4)
                                }
                            }
                        }
                    }
                }

                if let job = model.jobs.selectedJob {
                    AdminCard {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("Job Detail").font(.headline)
                                Spacer()
                                AdminPill(text: (job.status ?? "—").uppercased(), color: AdminTint.status(job.status))
                            }
                            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 8) {
                                GridRow { AdminKeyValue(title: "Job ID", value: job.id); AdminKeyValue(title: "Action", value: job.action ?? "—") }
                                GridRow { AdminKeyValue(title: "Actor", value: job.actorUserId ?? "—"); AdminKeyValue(title: "Progress", value: "\(job.completed ?? 0) / \(job.total ?? 0)") }
                                GridRow { AdminKeyValue(title: "Created", value: AdminFormat.date(job.createdAt)); AdminKeyValue(title: "Updated", value: AdminFormat.date(job.updatedAt)) }
                            }
                            Divider()
                            Text("Sanitized Results").font(.subheadline.weight(.semibold))
                            Text(job.results?.displayText ?? "—")
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.black.opacity(0.16), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
            }
        }
        .task { await load() }
    }

    private func load() async {
        await model.jobs.load(client: model.client, status: status)
    }
}
