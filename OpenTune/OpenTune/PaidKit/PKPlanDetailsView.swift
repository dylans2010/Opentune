import SwiftUI

struct PKPlanDetailsView: View {
    let plan: PKPlan
    @Environment(\.dismiss) private var dismiss
    @State private var showActivation = false

    private var features: [PKFeature] {
        plan.resolvedFeatures
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 16) {
                    PKPlanIcon(plan: plan, size: 72)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(plan.name)
                            .font(.title2.bold())
                        if !plan.shortDescription.isEmpty {
                            Text(plan.shortDescription)
                                .font(.subheadline)
                                .foregroundStyle(AppTheme.subtle)
                        }
                        Text(plan.isFree ? "Default membership" : (plan.isLifetime ? "Lifetime membership" : durationLabel))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(PKAppearance.planColor(plan))
                        Label(plan.deviceAllowanceText, systemImage: "laptopcomputer.and.iphone")
                            .font(.caption)
                            .foregroundStyle(AppTheme.subtle)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.top, 8)

                if !plan.description.isEmpty {
                    Text(plan.description)
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !features.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Included Capabilities")
                            .font(.headline)
                        ForEach(features) { feature in
                            PKPlanFeatureRow(feature: feature, isIncluded: true, tint: PKAppearance.planColor(plan))
                        }
                    }
                    .padding()
                    .background(AppTheme.secondaryBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }

                if !plan.isFree {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Listenify does not sell plans inside this screen.", systemImage: "info.circle")
                            .font(.footnote.weight(.semibold))
                        Text("Plans are activated with an activation key from Listenify. Pricing and purchases are not part of this release.")
                            .font(.footnote)
                            .foregroundStyle(AppTheme.subtle)
                    }
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(AppTheme.secondaryBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }

                if !plan.isFree {
                    Button {
                        Haptics.selection()
                        showActivation = true
                    } label: {
                        Label("Activate This Plan", systemImage: "key.horizontal.fill")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .tint(PKAppearance.planColor(plan))
                    .accessibilityIdentifier("pk-plan-details-activate")
                }
            }
            .padding(20)
        }
        .navigationTitle(plan.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Done") { dismiss() }
            }
        }
        .sheet(isPresented: $showActivation) {
            NavigationStack {
                PKActivatePlanView()
            }
            .presentationDetents([.fraction(0.68), .large])
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(34)
        }
    }

    private var durationLabel: String {
        guard let days = plan.durationDays else { return "Configurable duration" }
        if days % 365 == 0 { return "\(days / 365) year\(days == 365 ? "" : "s")" }
        if days % 30 == 0 { return "\(days / 30) month\(days == 30 ? "" : "s")" }
        return "\(days) days"
    }
}
