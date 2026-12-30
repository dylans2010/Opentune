import OpenAuthKit
import SwiftUI

/// Settings → Your Plan. Free users see available plans and activation
/// options; paid users see their membership, capabilities, history and
/// refresh controls. No subscription or billing interfaces are shown.
struct PKManagePlanView: View {
    @EnvironmentObject private var authManager: OpenAuthManager
    @State private var manager = PKManager.shared
    @State private var showActivation = false
    @State private var showComparison = false
    @State private var showHistory = false
    @State private var showAccountBoard = false
    @State private var selectedPlan: PKPlan?

    var body: some View {
        Group {
            if !manager.isEnabled {
                ContentUnavailableView(
                    "Paid Plans Unavailable",
                    systemImage: "key.slash",
                    description: Text("Paid Plans are currently turned off. Your existing membership is kept.")
                )
            } else {
                content
            }
        }
        .navigationTitle("Your Plan")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if manager.isEnabled, authManager.isAuthenticated {
                manager.accountDidChange(accountID: authManager.currentUser?.id)
            }
        }
        .sheet(isPresented: $showActivation) {
            NavigationStack {
                PKActivatePlanView()
            }
        }
        .sheet(isPresented: $showComparison) {
            NavigationStack {
                PKPlanComparisonView()
            }
        }
        .sheet(isPresented: $showHistory) {
            NavigationStack {
                PKRedemptionHistoryView()
            }
        }
        .sheet(item: $selectedPlan) { plan in
            NavigationStack {
                PKPlanDetailsView(plan: plan)
            }
        }
        .sheet(isPresented: $showAccountBoard) {
            OpenTuneAccountBoard(featureContext: "Paid Plans")
        }
    }

    private var content: some View {
        List {
            Section("Current Membership") {
                PKPlanStatusView()
                if let error = manager.lastError, manager.membershipStatus != .active, manager.membershipSource != .offline {
                    Label(error.localizedDescription, systemImage: "wifi.exclamationmark")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            PKPatreonSectionView()

            if manager.membershipStatus == .active {
                if !manager.features.isEmpty {
                    Section("Included Capabilities") {
                        ForEach(manager.features) { feature in
                            PKPlanFeatureRow(
                                feature: feature,
                                isIncluded: true,
                                tint: PKAppearance.planColor(manager.currentPlan)
                            )
                        }
                    }
                }
                Section("Membership") {
                    Button {
                        Haptics.selection()
                        Task { await manager.refreshEntitlements(force: true) }
                    } label: {
                        HStack(spacing: 10) {
                            Label("Refresh Membership", systemImage: "arrow.clockwise")
                            if manager.isRefreshing {
                                Spacer()
                                ProgressView().controlSize(.small)
                            }
                        }
                    }
                    .disabled(manager.isRefreshing)
                    .accessibilityIdentifier("pk-refresh-membership")

                    Button {
                        Haptics.selection()
                        showActivation = true
                    } label: {
                        Label("Redeem Another Key", systemImage: "key.horizontal.fill")
                    }
                    .accessibilityIdentifier("pk-redeem-another-key")

                    Button {
                        Haptics.selection()
                        showHistory = true
                    } label: {
                        Label("Redemption History", systemImage: "clock.arrow.circlepath")
                    }
                    .accessibilityIdentifier("pk-redemption-history")
                }
                if let updated = manager.lastUpdated {
                    Section {
                        Text("Last refreshed \(updated.formatted(date: .abbreviated, time: .shortened)).")
                            .font(.caption)
                            .foregroundStyle(AppTheme.subtle)
                    } footer: {
                        Text("Memberships sync across devices when you sign in. If you are offline, PaidKit uses the last verified membership snapshot until it expires. Immediate remote revocation cannot be guaranteed while a device is offline.")
                    }
                }
            } else {
                if !authManager.isAuthenticated {
                    Section("Listenify Account") {
                        Button {
                            Haptics.selection()
                            showAccountBoard = true
                        } label: {
                            Label("Sign In or Create Account", systemImage: "person.crop.circle.badge.plus")
                        }
                        .accessibilityIdentifier("pk-plan-sign-in")
                    }
                }

                Section("Available Plans") {
                    ForEach(manager.paidPlans) { plan in
                        Button {
                            Haptics.selection()
                            selectedPlan = plan
                        } label: {
                            PKPlanCard(plan: plan)
                        }
                        .buttonStyle(.plain)
                        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                        .listRowBackground(Color.clear)
                        .accessibilityIdentifier("pk-plan-\(plan.id)")
                    }
                    if manager.paidPlans.isEmpty {
                        HStack(spacing: 10) {
                            if manager.isLoadingPlans { ProgressView().controlSize(.small) }
                            Text(manager.isLoadingPlans ? "Loading plans…" : "Plans could not be loaded. Pull to refresh.")
                                .font(.footnote)
                                .foregroundStyle(AppTheme.subtle)
                        }
                    }
                }

                Section {
                    Button {
                        Haptics.selection()
                        showComparison = true
                    } label: {
                        Label("Compare Plans", systemImage: "rectangle.split.3x1")
                    }
                    .accessibilityIdentifier("pk-compare-plans")

                    Button {
                        Haptics.selection()
                        showActivation = true
                    } label: {
                        Label("Activate a Plan", systemImage: "key.horizontal.fill")
                            .fontWeight(.semibold)
                    }
                    .accessibilityIdentifier("pk-activate-plan")
                } footer: {
                    Text("Plans are activated with an activation key from Listenify. There are no in-app purchases, subscriptions or automatic renewals in this version.")
                }
            }

            PKManagementPlanSection()
        }
        .refreshable {
            await manager.refreshEntitlements(force: true)
            await manager.loadCatalogIfNeeded()
        }
    }
}
