import SwiftUI

/// Polished confirmation that renders the actual server response. It never
/// infers membership from the activation key prefix.
struct PKActivationSuccessView: View {
    let response: PKActivationResponse
    var accountEmail: String? = nil
    var onManagePlan: (() -> Void)?
    var onDone: (() -> Void)?

    @State private var appeared = false

    private var plan: PKPlan { response.plan }
    private var entitlement: PKEntitlement { response.entitlement }
    private var accent: Color { PKAppearance.planColor(plan) }

    private var accountLabel: String {
        let email = accountEmail?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return email.isEmpty ? "—" : email
    }

    private var activatedAt: Date {
        response.redeemedAt ?? entitlement.activatedAt
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                heroCard
                detailsCard
                accountCard
                if !response.features.isEmpty {
                    featuresCard
                }
                actionButtons
            }
            .padding(20)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared ? 0 : 14)
        }
        .scrollIndicators(.hidden)
        .background(
            LinearGradient(
                colors: [accent.opacity(0.10), AppTheme.secondaryBackground.opacity(0.25), Color.clear],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
        .onAppear {
            withAnimation(.spring(response: 0.55, dampingFraction: 0.82)) {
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

    // MARK: - Hero

    private var heroCard: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(accent.opacity(0.14))
                    .frame(width: 104, height: 104)
                Circle()
                    .strokeBorder(accent.opacity(0.22), lineWidth: 1)
                    .frame(width: 120, height: 120)
                PKPlanIcon(plan: plan, size: 68)
                    .scaleEffect(appeared ? 1 : 0.72)
            }
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 30))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .green)
                    .background(Circle().fill(AppTheme.secondaryBackground).frame(width: 30, height: 30))
                    .offset(x: -8, y: -6)
                    .scaleEffect(appeared ? 1 : 0.4)
            }
            .padding(.top, 4)

            Text("PLAN ACTIVATED")
                .font(.caption2.weight(.bold))
                .tracking(1.2)
                .foregroundStyle(.green)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.green.opacity(0.12), in: Capsule())

            Text(plan.name)
                .font(.title.bold())
                .multilineTextAlignment(.center)
                .foregroundStyle(AppTheme.primaryText)

            if !plan.shortDescription.isEmpty {
                Text(plan.shortDescription)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.subtle)
                    .multilineTextAlignment(.center)
            }

            HStack(spacing: 6) {
                Image(systemName: "laptopcomputer.and.iphone")
                    .font(.caption.weight(.semibold))
                Text(plan.deviceAllowanceText)
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(accent)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(accent.opacity(0.10), in: Capsule())
        }
        .padding(22)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(AppTheme.secondaryBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(accent.opacity(0.18), lineWidth: 1)
        )
    }

    // MARK: - Details

    private var detailsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Membership Details")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppTheme.subtle)
                .padding(.bottom, 12)

            detailRow(icon: "checkmark.seal.fill", tint: .green, title: "Status", value: "Active")
            rowDivider
            detailRow(icon: "calendar.badge.plus", tint: accent, title: "Activated", value: activatedAt.formatted(date: .abbreviated, time: .shortened))
            rowDivider
            if entitlement.isLifetime {
                detailRow(icon: "infinity", tint: accent, title: "Expires", value: "Never — Lifetime")
            } else if let expiresAt = entitlement.expiresAt {
                detailRow(icon: "calendar.badge.clock", tint: accent, title: "Expires", value: expiresAt.formatted(date: .abbreviated, time: .shortened))
            } else {
                detailRow(icon: "calendar.badge.clock", tint: accent, title: "Expires", value: "—")
            }
            rowDivider
            detailRow(icon: "laptopcomputer.and.iphone", tint: accent, title: "Devices", value: plan.deviceAllowanceText)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.secondaryBackground, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var accountCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            detailRow(icon: "envelope.fill", tint: accent, title: "Listenify Account", value: accountLabel)
            Text("Your membership belongs to this account. Redeem this key on each eligible personal device, up to this plan's device limit. At the limit, remove an existing device first.")
                .font(.caption)
                .foregroundStyle(AppTheme.subtle)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.secondaryBackground, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var featuresCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Included Capabilities")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppTheme.subtle)
            VStack(spacing: 0) {
                ForEach(Array(response.features.enumerated()), id: \.element.id) { index, feature in
                    PKPlanFeatureRow(feature: feature, isIncluded: true, tint: accent)
                    if index < response.features.count - 1 {
                        rowDivider
                    }
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.secondaryBackground, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var rowDivider: some View {
        Divider()
            .opacity(0.45)
            .padding(.vertical, 10)
    }

    private func detailRow(icon: String, tint: Color, title: String, value: String) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: icon)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 24, height: 24)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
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
        VStack(spacing: 10) {
            Button {
                Haptics.selection()
                (onManagePlan ?? onDone)?()
            } label: {
                Text("Manage Plan")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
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
                    .padding(.vertical, 8)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .accessibilityIdentifier("pk-activation-done")
        }
        .padding(.top, 2)
    }
}
