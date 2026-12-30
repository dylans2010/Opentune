import SwiftUI

struct ReplacementChallengesView: View {
    @Environment(ManagementModel.self) private var model
    @State private var accountId = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                AdminPageHeader(
                    title: "Replacement Challenges",
                    subtitle: "Short-lived, account- and device-bound confirmation tokens for explicit different-key replacement. Token hashes are never shown.",
                    isLoading: model.replacementChallenges.isLoading
                ) {
                    Task { await load() }
                }
                if let error = model.replacementChallenges.error { AdminNotice(text: error, isError: true) }

                AdminCard {
                    HStack(spacing: 12) {
                        TextField("Filter by account identifier", text: $accountId)
                        Button("Apply Filter") { Task { await load() } }
                    }
                }

                AdminCard {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Replacement Challenges").font(.headline)
                            Spacer()
                            Text("\(model.replacementChallenges.total) total").font(.caption).foregroundStyle(.secondary)
                        }
                        if model.replacementChallenges.challenges.isEmpty {
                            Text("No replacement challenges match this filter.").font(.callout).foregroundStyle(.secondary)
                        } else {
                            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                                GridRow {
                                    Text("Challenge").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Account").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Device").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Old Key").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Old Entitlement").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Old Version").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Created").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Expires").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text("Consumed").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                }
                                Divider()
                                ForEach(model.replacementChallenges.challenges) { item in
                                    GridRow {
                                        Text(AdminFormat.short(item.id, limit: 14)).font(.caption.monospaced()).help(item.id)
                                        Text(AdminFormat.short(item.accountId, limit: 18)).font(.caption.monospaced()).help(item.accountId ?? "")
                                        Text(AdminFormat.short(item.deviceId, limit: 16)).font(.caption.monospaced()).help(item.deviceId ?? "")
                                        Text(AdminFormat.short(item.oldKeyId, limit: 12)).font(.caption.monospaced()).help(item.oldKeyId ?? "")
                                        Text(AdminFormat.short(item.oldEntitlementId, limit: 12)).font(.caption.monospaced()).help(item.oldEntitlementId ?? "")
                                        Text("\(item.oldVersion ?? 0)").font(.caption.monospaced())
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
        }
        .task { await load() }
    }

    private func load() async {
        await model.replacementChallenges.load(client: model.client, accountId: accountId)
    }
}
