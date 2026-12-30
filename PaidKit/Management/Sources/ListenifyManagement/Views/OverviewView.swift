import SwiftUI

struct OverviewView: View {
    @Environment(ManagementModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                AdminPageHeader(
                    title: "Overview",
                    subtitle: "Live PaidKit counts from the Management API. Values come from the server, not local estimates.",
                    isLoading: model.overviewLoading
                ) {
                    Task { await model.loadOverview() }
                }
                if let error = model.overviewError {
                    AdminNotice(text: error, isError: true)
                }
                if let stats = model.overviewStats {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 12)], spacing: 12) {
                        AdminMetricCard(title: "Active Memberships", value: "\(stats.activeMemberships ?? 0)", tint: .green)
                        AdminMetricCard(title: "Active Devices", value: "\(stats.activeDevices ?? 0)", tint: .blue)
                        AdminMetricCard(title: "Available Keys", value: "\(stats.available ?? 0)", tint: .accentColor)
                        AdminMetricCard(title: "Redeemed Keys", value: "\(stats.redeemed ?? 0)", tint: .purple)
                        AdminMetricCard(title: "Revoked Keys", value: "\(stats.revoked ?? 0)", tint: .red)
                        AdminMetricCard(title: "Expired Keys", value: "\(stats.expired ?? 0)", tint: .orange)
                        AdminMetricCard(title: "Disabled Keys", value: "\(stats.disabled ?? 0)", tint: .secondary)
                        AdminMetricCard(title: "Total Keys", value: "\(stats.total ?? 0)", tint: .primary)
                    }
                } else if model.overviewLoading {
                    ProgressView("Loading overview…")
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(40)
                }

                AdminCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Protection workspace").font(.headline)
                        Text("Each sidebar section maps to one protection domain. Read-only roles can inspect records. Role-gated actions stay on the server and also require owner step-up for production credentials.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        if let role = model.actorRole {
                            HStack(spacing: 8) {
                                Text("Signed in role:").font(.callout)
                                AdminPill(text: role.uppercased(), color: role == "owner" ? .purple : .accentColor)
                            }
                        }
                    }
                }
            }
        }
        .task { await model.loadOverview() }
    }
}
