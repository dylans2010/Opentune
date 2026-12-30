import SwiftUI

/// Polished confirmation that renders the actual server response. It never
/// infers membership from the activation key prefix.
struct PKActivationSuccessView: View {
    let response: PKActivationResponse
    var onManagePlan: (() -> Void)?
    var onDone: (() -> Void)?

    @State private var appeared = false

    private var plan: PKPlan { response.plan }
    private var entitlement: PKEntitlement { response.entitlement }
    private var accent: Color { PKAppearance.planColor(plan) }

    private var accountLabel: String {
        entitlement.accountID
    }

    private var maskedKey: String {
        let value = response.maskedKey ?? entitlement.maskedKeyReference ?? ""
        return value.isEmpty ? "—" : value
    }

    private var activatedAt: Date {
        response.redeemedAt ?? entitlement.activatedAt
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                ZStack {
                    Circle()
                        .fill(accent.opacity(0.16))
                        .frame(width: 96, height: 96)
                    PKPlanIcon(plan: plan, size: 66)
                        .scaleEffect(appeared ? 1 : 0.6)
                        .opacity(appeared ? 1 : 0)
                }
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 30))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .green)
                        .background(Circle().fill(AppTheme.secondaryBackground).frame(width: 30, height: 30))
                        .scaleEffect(appeared ? 1 : 0.2)
                        .opacity(appeared ? 1 : 0)
                }
                .padding(.top, 12)

                VStack(spacing: 6) {
                    Text("Plan Activated")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.green)
                        .textCase(.uppercase)
                    Text(plan.name)
                        .font(.title.bold())
                        .multilineTextAlignment(.center)
                    if !plan.shortDescription.isEmpty {
                        Text(plan.shortDescription)
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.subtle)
                            .multilineTextAlignment(.center)
                    }
                }

                statusCard
                featuresCard
                accountCard
                actionButtons
            }
            .padding(20)
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared ? 0 : 12)
        }
        .background(AppTheme.secondaryBackground.opacity(0.35))
        .onAppear {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.75)) {
                appeared = true
            }
            Haptics.notification(.success)
        }
        .sensoryFeedback(.success, trigger: appeared)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Done") { onDone?() }
                    .accessibilityIdentifier("pk-activation-done-toolbar")
            }
        }
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            detailRow("Membership", "Active")
            detailRow("Activated", activatedAt.formatted(date: .abbreviated, time: .shortened))
            if entitlement.isLifetime {
                detailRow("Expires", "Never — Lifetime")
            } else if let expiresAt = entitlement.expiresAt {
                detailRow("Expires", expiresAt.formatted(date: .abbreviated, time: .shortened))
            } else {
                detailRow("Expires", "—")
            }
            detailRow("Activation Key", maskedKey)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.secondaryBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var featuresCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Included Capabilities")
                .font(.headline)
            if response.features.isEmpty {
                Text("This plan includes the Listenify Free experience.")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.subtle)
            } else {
                ForEach(response.features) { feature in
                    PKPlanFeatureRow(feature: feature, isIncluded: true, tint: accent)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.secondaryBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var accountCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Account")
                .font(.headline)
            detailRow("Listenify Account", accountLabel)
            Text("Your membership belongs to this account and is available on every device where you sign in.")
                .font(.caption)
                .foregroundStyle(AppTheme.subtle)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.secondaryBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
                .font(.footnote)
                .foregroundStyle(AppTheme.subtle)
            Spacer(minLength: 8)
            Text(value)
                .font(.footnote.weight(.medium))
                .foregroundStyle(AppTheme.primaryText)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }
}

private extension PKActivationSuccessView {
    var actionButtons: some View {
        VStack(spacing: 12) {
            Button {
                Haptics.selection()
                (onManagePlan ?? onDone)?()
            } label: {
                Text("Manage Plan")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(accent)
            .accessibilityIdentifier("pk-activation-manage-plan")

            Button {
                Haptics.selection()
                onDone?()
            } label: {
                Text("Done")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .accessibilityIdentifier("pk-activation-done")
        }
        .frame(maxWidth: 460)
    }
}
