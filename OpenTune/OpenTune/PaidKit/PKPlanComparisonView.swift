import SwiftUI

struct PKPlanComparisonView: View {
    @State private var manager = PKManager.shared
    @State private var showActivation = false

    private var plans: [PKPlan] {
        [manager.freePlan] + manager.paidPlans
    }

    private var allFeatures: [PKFeature] {
        var seen = Set<String>()
        var list: [PKFeature] = []
        for feature in PKFeature.registered {
            if seen.insert(feature.id).inserted { list.append(feature) }
        }
        for plan in plans {
            for feature in plan.resolvedFeatures where seen.insert(feature.id).inserted {
                list.append(feature)
            }
        }
        return list
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Every plan is configured by Listenify. Capabilities are listed exactly as the backend provides them.")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.subtle)

                ForEach(plans) { plan in
                    VStack(alignment: .leading, spacing: 12) {
                        PKPlanCard(
                            plan: plan,
                            badge: manager.currentPlan.id == plan.id && manager.membershipStatus == .active ? "Current" : nil,
                            isHighlighted: manager.currentPlan.id == plan.id
                        )
                        Label(plan.deviceAllowanceText, systemImage: "laptopcomputer.and.iphone")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(plan.isFree ? AppTheme.subtle : PKAppearance.planColor(plan))
                            .padding(.horizontal, 4)
                        if plan.isFree {
                            Text("No activation key is needed for the free plan.")
                                .font(.caption)
                                .foregroundStyle(AppTheme.subtle)
                                .padding(.horizontal, 4)
                        } else {
                            let included = Set(plan.resolvedFeatures.map(\.id))
                            VStack(alignment: .leading, spacing: 10) {
                                ForEach(allFeatures) { feature in
                                    PKPlanFeatureRow(
                                        feature: feature,
                                        isIncluded: included.contains(feature.id),
                                        showsIncludedState: true,
                                        tint: PKAppearance.planColor(plan)
                                    )
                                }
                            }
                            .padding(.horizontal, 4)
                        }
                    }
                }

                Button {
                    Haptics.selection()
                    showActivation = true
                } label: {
                    Label("Activate a Plan", systemImage: "key.horizontal.fill")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .accessibilityIdentifier("pk-comparison-activate")
            }
            .padding(20)
        }
        .navigationTitle("Compare Plans")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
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

    @Environment(\.dismiss) private var dismiss
}
