import SwiftUI

struct PKRedemptionHistoryView: View {
    @State private var manager = PKManager.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if manager.redemptionHistory.isEmpty && manager.membershipEvents.isEmpty {
                ContentUnavailableView(
                    "No Redemptions Yet",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("Activation keys you redeem will appear here.")
                )
            } else {
                if !manager.redemptionHistory.isEmpty {
                    Section("Redeemed Keys") {
                        ForEach(manager.redemptionHistory) { record in
                            HStack(spacing: 12) {
                                Image(systemName: "key.horizontal.fill")
                                    .foregroundStyle(AppTheme.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(manager.planName(for: record.planID))
                                        .font(.subheadline.weight(.semibold))
                                    Text(record.maskedKey.isEmpty ? "Masked key unavailable" : record.maskedKey)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(AppTheme.subtle)
                                }
                                Spacer()
                                Text(record.redeemedAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.subtle)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                if !manager.membershipEvents.isEmpty {
                    Section("Membership Events") {
                        ForEach(Array(manager.membershipEvents.enumerated()), id: \.offset) { _, event in
                            HStack {
                                Label(eventTitle(event.eventType), systemImage: eventIcon(event.eventType))
                                    .font(.subheadline)
                                Spacer()
                                Text(event.createdAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.subtle)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Redemption History")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
    }

    private func eventTitle(_ type: String) -> String {
        switch type {
        case "activated": return "Membership activated"
        case "revoked": return "Membership revoked"
        case "expired": return "Membership expired"
        case "renewed": return "Membership renewed"
        default: return type.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    private func eventIcon(_ type: String) -> String {
        switch type {
        case "activated": return "checkmark.seal.fill"
        case "revoked": return "xmark.seal.fill"
        default: return "clock"
        }
    }
}
