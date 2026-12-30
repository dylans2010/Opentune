import SwiftUI

struct PKPlanStatusView: View {
    @State private var manager = PKManager.shared

    private var statusColor: Color {
        switch manager.membershipStatus {
        case .active: return .green
        case .expired: return .orange
        case .revoked: return .red
        case .free: return .secondary
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                PKPlanIcon(plan: manager.currentPlan, size: 56)
                VStack(alignment: .leading, spacing: 3) {
                    Text(manager.currentPlan.name)
                        .font(.title3.bold())
                        .foregroundStyle(AppTheme.primaryText)
                    HStack(spacing: 6) {
                        Circle()
                            .fill(statusColor)
                            .frame(width: 8, height: 8)
                        Text(manager.membershipStatus.title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(statusColor)
                        if manager.membershipSource == .offline {
                            Text("• Offline")
                                .font(.caption)
                                .foregroundStyle(AppTheme.subtle)
                        }
                    }
                }
                Spacer()
            }

            if let entitlement = manager.currentEntitlement {
                VStack(alignment: .leading, spacing: 8) {
                    statusRow("Activated", dateText(entitlement.activatedAt))
                    if entitlement.isLifetime && manager.membershipStatus == .active {
                        statusRow("Expires", "Never — Lifetime")
                    } else if let expiresAt = entitlement.expiresAt {
                        statusRow("Expires", dateText(expiresAt))
                    }
                    if let days = manager.remainingMembershipDays, manager.membershipStatus == .active {
                        statusRow("Remaining", "\(days) day\(days == 1 ? "" : "s")")
                    }
                    if let account = manager.accountID {
                        statusRow("Account", account)
                    }
                    if manager.membershipStatus == .active {
                        statusRow("Devices", manager.currentPlan.deviceAllowanceText)
                    }
                }
                .font(.footnote)
            } else {
                Text("Your account uses Listenify Free. Activate a plan with an activation key to add benefits.")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.subtle)
            }

            if let offlineUntil = manager.offlineValidUntil, manager.membershipSource == .offline {
                Label("Offline access verified until \(dateText(offlineUntil)). Connect to refresh your membership.", systemImage: "wifi.slash")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 4)
    }

    private func statusRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .foregroundStyle(AppTheme.subtle)
            Spacer(minLength: 8)
            Text(value)
                .foregroundStyle(AppTheme.primaryText)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }

    private func dateText(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .omitted)
    }
}
